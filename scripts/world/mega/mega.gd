extends Node3D

## The Mega Map: 12 km of land with an airport, room for a city, a test area and back roads
## between them. None of it is stored. When the map loads, this builds it from the seed
## (which the host sends with the rest of the session), so every computer has the same
## land, roads and collision. The scene (written by tools/build_mega.gd) holds only the sky.
##
## mega_layout.gd says where things are and lays out the roads; mega_terrain.gd makes the
## land. This script turns them into what is seen and stood on:
##   - Ground: a Terrain3D with the Range's textures, 4 m between heights.
##   - Roads: strips of mesh with their own collision, lying in the cutting the land has
##     under them. Beyond ROAD_SEEN they are not drawn: the land under a road is painted
##     grey, which is what a road looks like from that far.
##   - The airport's concrete and the test area: level slabs.

const Layout := preload("res://scripts/world/mega/mega_layout.gd")
const Land := preload("res://scripts/world/mega/mega_terrain.gd")
const Surfaces := preload("res://scripts/world/surfaces.gd")
const Meadow := preload("res://scripts/world/meadow.gd")
const Woods := preload("res://scripts/world/mega/mega_forest.gd")
const Town := preload("res://scripts/world/mega/mega_city.gd")
const Details := preload("res://scripts/world/mega/mega_details.gd")
const PAVING := preload("res://scripts/world/mega/mega_paving.gdshader")

const SEED := 20261207
const SEEN := 16000.0 # m: the camera sees this far here whatever the view distance setting
const ROAD_SEEN := 650.0
const SOLID := 1 # the collision layer and mask of the Range's ground
# Terrain3D's paint layers: file name, texture size, depth of relief and two numbers that hide
# the repeat (the Range's values, from assets/range/terrain.tscn).
const GROUND_TEXTURES := [["meadow", 0.37, 0.82, 0.20, 0.39], ["earth", 0.42, 0.83, 0.35, 0.44],
	["slate", 0.065, 0.76, 0.18, 0.5], ["snow", 0.17, 0.65, 0.0, 0.0]]

var map_seed := SEED
var land: Land
var roads: Array[Dictionary] = []
var build_ms := 0
var city: Town
var details: Details
var prepared := {}

var _terrain: Node3D
var _slab_material := {}


static func prepare_seed(seed_number: int) -> Dictionary:
	if seed_number == 0:
		seed_number = SEED
	var map_roads := Layout.roads(seed_number)
	var ground := Land.new(seed_number)
	ground.shape()
	Layout.profile(map_roads, ground.base_height)
	ground.finish(map_roads)
	var town := Town.plan(seed_number)
	return {"roads": map_roads, "land": ground, "city": town,
		"details": Details.plan(seed_number, town, map_roads, ground),
		"forest": Woods.plan(ground, seed_number)}


func _ready() -> void:
	process_priority = 100 # after the players, whose script sets the camera's view distance every frame
	var started := Time.get_ticks_msec()
	if prepared.is_empty():
		prepared = prepare_seed(map_seed)
	roads = prepared.roads
	land = prepared.land
	_lay_ground()
	_lay_beyond()
	_lay_roads()
	_lay_airport()
	_lay_test_area()
	city = Town.new()
	city.name = "City"
	city.map_seed = map_seed
	city.made = prepared.city
	add_child(city)
	details = Details.new()
	details.name = "Details"
	details.map_seed = map_seed
	details.roads = roads
	details.land = land
	details.city = city
	details.made = prepared.details
	add_child(details)
	_place_markers()
	var forest := Woods.new()
	forest.name = "Forest"
	forest.land = land
	forest.map_seed = map_seed
	forest.prepared = prepared.forest
	add_child(forest)
	prepared = {}
	if DisplayServer.get_name() != "headless":
		var meadow := Meadow.new()
		meadow.name = "Meadow"
		meadow.terrain = _terrain
		meadow.extent = Land.HALF
		meadow.grass_line = Vector2(Land.TREE_LINE - 60.0, Land.TREE_LINE)
		add_child(meadow)
	build_ms = Time.get_ticks_msec() - started
	print("Mega Map built in %d ms (land %s)" % [build_ms, land.timings])


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	camera.far = maxf(camera.far, SEEN)
	if camera != _terrain.call("get_camera"):
		_terrain.call("set_camera", camera)
	# Terrain3D draws its finest ground round the camera, and moves it there on its physics tick.
	# It switches that tick off for good when it finds no camera, which is how this map starts
	# (the land is built before the player is), and setting the camera does not switch it back on.
	# Left off, the fine ground stays at the middle of the map and the rest is drawn 16 to 64 m coarse.
	if not _terrain.is_physics_processing():
		_terrain.set_physics_process(true)


func height_at(x: float, z: float) -> float:
	return land.height_at(x, z)


# Where "tp <place>" goes: a spot on the ground and the way to face, or nothing.
func place(place_name: String) -> Array:
	if not Layout.PLACES.has(place_name):
		return []
	var spot: Vector2 = Layout.PLACES[place_name][0]
	return [Vector3(spot.x, _floor_at(spot) + 0.1, spot.y), deg_to_rad(-Layout.PLACES[place_name][1])]


func place_names() -> Array:
	return Layout.PLACES.keys()


# The top of whatever is underfoot at a spot: the concrete of a level area, or the land.
func _floor_at(spot: Vector2) -> float:
	for zone: Dictionary in Layout.ZONES:
		if zone.rect.has_point(spot):
			return zone.level
	for road in roads:
		var points: PackedVector2Array = road.points
		var nearest := Layout._nearest(points, spot)
		if points[nearest].distance_to(spot) < 30.0:
			return road.heights[nearest]
	return land.height_at(spot.x, spot.y)


func _place_markers() -> void:
	var spawn := Marker3D.new()
	spawn.name = "PlayerSpawn"
	spawn.position = place("airport")[0]
	add_child(spawn)
	var starter := Marker3D.new()
	starter.name = "StarterProps"
	starter.position = spawn.position + Vector3(4.0, -0.1, -14.0)
	add_child(starter)


# ---------------------------------------------------------------------------
# Land
# ---------------------------------------------------------------------------

func _lay_ground() -> void:
	# Terrain3D's classes are asked for by name: an older full build gets Terrain3D from the
	# update, after this script is read. The textures are the Range's, in a list of this
	# map's own (the Range's winter look repaints the Range's list).
	_terrain = ClassDB.instantiate(&"Terrain3D")
	_terrain.name = "Ground"
	var textures := []
	for layer in GROUND_TEXTURES.size():
		var texture: Resource = ClassDB.instantiate(&"Terrain3DTextureAsset")
		var from: Array = GROUND_TEXTURES[layer]
		texture.set("name", from[0])
		texture.set("id", layer)
		texture.set("albedo_texture", load("res://assets/range/surfaces/%s_albedo_height.png" % from[0]))
		texture.set("normal_texture", load("res://assets/range/surfaces/%s_normal_roughness.png" % from[0]))
		texture.set("uv_scale", from[1])
		texture.set("normal_depth", from[2])
		texture.set("detiling_rotation", from[3])
		texture.set("detiling_shift", from[4])
		textures.append(texture)
	var assets: Resource = ClassDB.instantiate(&"Terrain3DAssets")
	assets.set("texture_list", textures)
	_terrain.set("assets", assets)
	var material: Resource = ClassDB.instantiate(&"Terrain3DMaterial")
	material.set("world_background", 1) # level ground carries on beyond the edge
	material.set("projection_enabled", true)
	material.set("texture_filtering", 1)
	material.set("_shader_parameters", {"blend_sharpness": 0.52, "bias_distance": 180.0, "distant_normal_scale": 0.6})
	_terrain.set("material", material)
	add_child(_terrain)
	# Set once it is in the scene: before that, Terrain3D does not take these.
	_terrain.call("change_region_size", Land.REGION)
	_terrain.call("set_vertex_spacing", Land.SPACING)
	_terrain.call("set_mesh_lods", 8)
	_terrain.call("set_mesh_size", 64)
	assert(_terrain.call("get_region_size") == Land.REGION and is_equal_approx(_terrain.call("get_vertex_spacing"), Land.SPACING))
	var data: Object = _terrain.get("data")
	for index in Land.ACROSS * Land.ACROSS:
		var region: Object = ClassDB.instantiate(&"Terrain3DRegion")
		region.set("region_size", Land.REGION)
		region.set("vertex_spacing", Land.SPACING)
		@warning_ignore("integer_division")
		region.set("location", Vector2i(index % Land.ACROSS - Land.ACROSS / 2, index / Land.ACROSS - Land.ACROSS / 2))
		region.call("set_height_map", Image.create_from_data(Land.REGION, Land.REGION, false, Image.FORMAT_RF,
				land.heights[index].to_byte_array()))
		region.call("set_control_map", Image.create_from_data(Land.REGION, Land.REGION, false, Image.FORMAT_RF,
				land.controls[index]))
		region.call("set_color_map", Image.create_from_data(Land.REGION, Land.REGION, false, Image.FORMAT_RGBA8,
				land.tints[index]))
		region.call("sanitize_maps")
		data.call("add_region", region, false)
	land.controls.clear()
	land.tints.clear()
	data.call("update_maps")
	data.call("calc_height_range", true)
	# Terrain3D only draws it. Its own collision for a map this size took 4.5 s to make;
	# the height fields below hold the same heights and take a tenth of a second.
	_terrain.call("set_collision_mode", 0)
	var body := StaticBody3D.new()
	body.name = "GroundSolid"
	body.collision_layer = SOLID
	body.collision_mask = SOLID
	body.set_meta(&"terrain", _terrain) # surfaces.gd reads the paint under a tyre through this
	add_child(body)
	var side := Land.REGION
	for index in Land.ACROSS * Land.ACROSS:
		var column := index % Land.ACROSS
		@warning_ignore("integer_division")
		var line := index / Land.ACROSS
		var own := land.heights[index]
		# One more height each way than the region has: the first of the next region's.
		var east := land.heights[index + 1] if column < Land.ACROSS - 1 else PackedFloat32Array()
		var samples := PackedFloat32Array()
		for row in side:
			samples.append_array(own.slice(row * side, (row + 1) * side))
			samples.append(own[row * side + side - 1] if east.is_empty() else east[row * side])
		if line < Land.ACROSS - 1:
			var south := land.heights[index + Land.ACROSS]
			samples.append_array(south.slice(0, side))
			samples.append(south[side - 1] if east.is_empty() else land.heights[index + Land.ACROSS + 1][0])
		else:
			samples.append_array(samples.slice((side - 1) * (side + 1)))
		var field := HeightMapShape3D.new()
		field.map_width = side + 1
		field.map_depth = side + 1
		field.map_data = samples
		var shape := CollisionShape3D.new()
		shape.shape = field
		shape.position = Vector3(-Land.HALF + (column + 0.5) * side * Land.SPACING, 0.0, -Land.HALF + (line + 0.5) * side * Land.SPACING)
		shape.scale = Vector3(Land.SPACING, 1.0, Land.SPACING)
		body.add_child(shape)


# Past the edge the land carries on level, at height 0, without end.
func _lay_beyond() -> void:
	var ground := StaticBody3D.new()
	ground.name = "Outland"
	ground.collision_layer = SOLID
	ground.collision_mask = SOLID
	ground.set_meta(&"surface", Surfaces.GRASS)
	var shape := CollisionShape3D.new()
	shape.shape = WorldBoundaryShape3D.new()
	ground.add_child(shape)
	add_child(ground)


# ---------------------------------------------------------------------------
# Roads
# ---------------------------------------------------------------------------

func _paving(kind: int, half_width: float) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = PAVING
	material.set_shader_parameter("kind", kind)
	material.set_shader_parameter("half_width", half_width)
	return material


func _lay_roads() -> void:
	var holder := Node3D.new()
	holder.name = "Roads"
	add_child(holder)
	var bodies := {}
	var materials := {"paved": _paving(0, Layout.PAVED.half), "dirt": _paving(1, Layout.DIRT.half)}
	for kind: String in materials:
		var body := StaticBody3D.new()
		body.name = "RoadPaved" if kind == "paved" else "RoadDirt"
		body.collision_layer = SOLID
		body.collision_mask = SOLID
		body.set_meta(&"surface", Surfaces.ASPHALT if kind == "paved" else Surfaces.DIRT)
		holder.add_child(body)
		bodies[kind] = body
	for road in roads:
		_lay_road(road, holder, bodies[road.kind], materials[road.kind])
	# Where the three middle roads meet, a pad fills the corners between them.
	var hub_level: float = _floor_at(Layout.HUB)
	var pad := PackedVector3Array()
	for corner in 20:
		var around := Vector2.RIGHT.rotated(TAU * corner / 20.0) * 12.5
		pad.append(Vector3(Layout.HUB.x + around.x, hub_level - 0.012, Layout.HUB.y + around.y))
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var centre := Vector3(Layout.HUB.x, hub_level - 0.012, Layout.HUB.y)
	for corner in 20:
		for vertex: Vector3 in [centre, pad[corner], pad[(corner + 1) % 20]]:
			vertices.append(vertex)
			uvs.append(Vector2(0.0, 0.0))
			colors.append(Color(1.0, 1.0, 1.0, 0.0))
	_add_strip(holder, bodies.paved, materials.paved, vertices, uvs, colors, PackedInt32Array())


# One road: a strip of mesh six points across (bank, shoulder, the two edges of the surface,
# shoulder, bank), cut into lengths of about 200 m so that far lengths are not drawn.
func _lay_road(road: Dictionary, holder: Node3D, body: StaticBody3D, material: ShaderMaterial) -> void:
	var points: PackedVector2Array = road.points
	var levels: PackedFloat32Array = road.heights
	var spec: Dictionary = road.spec
	var count := points.size()
	var outer: float = spec.half + spec.shoulder
	var sides := [[-(outer + 2.2), -0.9], [-outer, -0.07], [-spec.half, 0.0], [spec.half, 0.0], [outer, -0.07], [outer + 2.2, -0.9]]
	# Keep a point at every bend and change of slope, and at least every 10 m.
	var kept := PackedInt32Array([0])
	var last := 0
	var last_heading := (points[1] - points[0]).normalized()
	var last_grade := (levels[1] - levels[0]) / Layout.STATION
	for i in range(1, count - 1):
		var heading := (points[i + 1] - points[i - 1]).normalized()
		var grade := (levels[i + 1] - levels[i - 1]) / (2.0 * Layout.STATION)
		if (i - last) * Layout.STATION >= 10.0 or absf(heading.angle_to(last_heading)) > deg_to_rad(2.5) \
				or absf(grade - last_grade) > 0.006:
			kept.append(i)
			last = i
			last_heading = heading
			last_grade = grade
	kept.append(count - 1)
	var length := (count - 1) * Layout.STATION
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var rows := 0
	var chunk_from := 0.0
	for k in kept.size():
		var i := kept[k]
		var along := i * Layout.STATION
		var heading := (points[mini(i + 1, count - 1)] - points[maxi(i - 1, 0)]).normalized()
		var across := Vector2(-heading.y, heading.x) # to the right of the way the road runs
		# No painted lines where the road runs into another.
		var paint := smoothstep(16.0, 22.0, minf(along, length - along))
		for side: Array in sides:
			var at: Vector2 = points[i] + across * side[0]
			vertices.append(Vector3(at.x, levels[i] + side[1], at.y))
			uvs.append(Vector2(side[0], along))
			colors.append(Color(1.0, 1.0, 1.0, paint))
		if rows > 0:
			var base := (rows - 1) * 6
			for side in 5:
				var a := base + side
				indices.append_array(PackedInt32Array([a, a + 6, a + 7, a, a + 7, a + 1]))
		rows += 1
		if (rows >= 2 and along - chunk_from >= 200.0) or k == kept.size() - 1:
			_add_strip(holder, body, material, vertices, uvs, colors, indices)
			# The next length starts on the row this one ended on.
			vertices = vertices.slice(vertices.size() - 6)
			uvs = uvs.slice(uvs.size() - 6)
			colors = colors.slice(colors.size() - 6)
			indices = PackedInt32Array()
			rows = 1
			chunk_from = along


# A piece of paving: what is seen, and the same triangles to drive on.
func _add_strip(holder: Node3D, body: StaticBody3D, material: ShaderMaterial, vertices: PackedVector3Array,
		uvs: PackedVector2Array, colors: PackedColorArray, indices: PackedInt32Array) -> void:
	if indices.is_empty():
		indices = PackedInt32Array(range(vertices.size()))
	# Kept near where it lies, so its far-off numbers stay exact on the graphics card.
	var origin := vertices[0]
	var local := PackedVector3Array()
	local.resize(vertices.size())
	for i in vertices.size():
		local[i] = vertices[i] - origin
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	for i in range(0, indices.size(), 3):
		var normal := (local[indices[i + 2]] - local[indices[i]]).cross(local[indices[i + 1]] - local[indices[i]])
		for corner in 3:
			normals[indices[i + corner]] += normal
	for i in normals.size():
		normals[i] = normals[i].normalized()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = local
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	var look := MeshInstance3D.new()
	look.mesh = mesh
	look.position = origin
	look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	look.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	look.visibility_range_end = ROAD_SEEN
	look.visibility_range_end_margin = 60.0
	look.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	holder.add_child(look)
	var faces := PackedVector3Array()
	faces.resize(indices.size())
	for i in indices.size():
		faces[i] = local[indices[i]]
	var solid := ConcavePolygonShape3D.new()
	solid.backface_collision = true
	solid.set_faces(faces)
	var shape := CollisionShape3D.new()
	shape.shape = solid
	shape.position = origin
	body.add_child(shape)


# ---------------------------------------------------------------------------
# Level slabs: the airport and the test area
# ---------------------------------------------------------------------------

# A level rectangle of paving with its top at `level`. `lengthwise` says which way its
# painted lines run: along x, or along z.
func _lay_slab(body: StaticBody3D, rect: Rect2, level: float, material: ShaderMaterial, lengthwise_x := true) -> void:
	var centre := rect.get_center()
	var box := BoxShape3D.new()
	box.size = Vector3(rect.size.x, 1.0, rect.size.y)
	var shape := CollisionShape3D.new()
	shape.shape = box
	shape.position = Vector3(centre.x, level - 0.5, centre.y)
	body.add_child(shape)
	var half := rect.size * 0.5
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	for corner: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		var at := corner * half
		vertices.append(Vector3(at.x, 0.0, at.y))
		uvs.append(Vector2(at.y, at.x) if lengthwise_x else Vector2(at.x, at.y))
		colors.append(Color.WHITE)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	var normals := PackedVector3Array()
	normals.resize(6)
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	var look := MeshInstance3D.new()
	look.mesh = mesh
	look.position = Vector3(centre.x, level, centre.y)
	look.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	look.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	body.add_child(look)


func _lay_airport() -> void:
	var level: float = Layout.AIRPORT.level
	var body := StaticBody3D.new()
	body.name = "AirportConcrete"
	body.collision_layer = SOLID
	body.collision_mask = SOLID
	body.set_meta(&"surface", Surfaces.ASPHALT)
	add_child(body)
	_lay_slab(body, Layout.RUNWAY, level, _paving(2, Layout.RUNWAY.size.x * 0.5))
	var taxiway := _paving(3, Layout.TAXIWAY.size.y * 0.5)
	_lay_slab(body, Layout.TAXIWAY, level, taxiway)
	for x: float in Layout.LINKS:
		_lay_slab(body, Rect2(x - Layout.LINK_WIDTH * 0.5, Layout.TAXIWAY.end.y, Layout.LINK_WIDTH,
				Layout.RUNWAY.position.y - Layout.TAXIWAY.end.y), level, taxiway, false)
	_lay_slab(body, Layout.APRON, level, _paving(4, 0.0))


func _lay_test_area() -> void:
	var level: float = Layout.TEST.level
	var rect: Rect2 = Layout.TEST.rect
	var body := StaticBody3D.new()
	body.name = "TestArea"
	body.collision_layer = SOLID
	body.collision_mask = SOLID
	body.set_meta(&"surface", Surfaces.ASPHALT)
	add_child(body)
	var material := _paving(5, 0.0)
	material.set_shader_parameter("centre", Layout.SKID_PAD)
	material.set_shader_parameter("strip", Layout.DRAG_STRIP)
	_lay_slab(body, rect, level, material)
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.5, 0.52, 0.55)
	paint.roughness = 0.9
	for ramp: Array in Layout.RAMPS:
		_lay_ramp(body, paint, Vector3(ramp[0].x, level, ramp[0].y), deg_to_rad(ramp[1]), ramp[2], ramp[3], ramp[4])
	for sign_text: Array in Layout.SIGNS:
		var label := Label3D.new()
		label.text = sign_text[1]
		label.font_size = 160
		label.pixel_size = 0.02
		label.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
		label.modulate = Color(1.0, 0.82, 0.3)
		label.position = Vector3(sign_text[0].x, level + 4.0, sign_text[0].y)
		label.visibility_range_end = 600.0
		add_child(label)


# A wedge to drive up: `length` long, rising to `height` at its far end, turned `yaw`.
func _lay_ramp(body: StaticBody3D, material: Material, at: Vector3, yaw: float, length: float, width: float, height: float) -> void:
	var w := width * 0.5
	# Along -z it climbs: low edge at z = 0, high edge at z = -length.
	var corners := PackedVector3Array([Vector3(-w, 0, 0), Vector3(w, 0, 0), Vector3(-w, 0, -length), Vector3(w, 0, -length),
		Vector3(-w, height, -length), Vector3(w, height, -length)])
	var solid := ConvexPolygonShape3D.new()
	solid.points = corners
	var shape := CollisionShape3D.new()
	shape.shape = solid
	shape.transform = Transform3D(Basis(Vector3.UP, yaw), at)
	body.add_child(shape)
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for face: Array in [[0, 4, 5, 1], [2, 3, 5, 4], [0, 2, 4], [1, 5, 3]]:
		for corner: int in ([face[0], face[1], face[2], face[0], face[2], face[3]] if face.size() == 4 else face):
			tool.add_vertex(corners[corner])
	tool.generate_normals()
	var mesh := tool.commit()
	mesh.surface_set_material(0, material)
	var look := MeshInstance3D.new()
	look.mesh = mesh
	look.transform = shape.transform
	look.visibility_range_end = 2500.0
	body.add_child(look)
