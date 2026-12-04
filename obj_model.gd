extends RefCounted

const MAX_BYTES := 2 * 1024 * 1024
const MAX_FILE_LABEL := "2 MiB"
const FILE_SIZE_ERROR := "Choose an OBJ up to " + MAX_FILE_LABEL + "."
const MAX_VERTICES := 50000
const MAX_TRIANGLES := 80000
const MAX_DIMENSION := 12.0
const MIN_DIMENSION := 0.05


# Only share geometry records. Comments, material libraries and file paths stay local.
static func geometry_bytes(data: PackedByteArray) -> PackedByteArray:
	if data.size() > MAX_BYTES:
		return PackedByteArray()
	var records := PackedStringArray()
	for raw_line in data.get_string_from_utf8().trim_prefix("\ufeff").split("\n"):
		var line := raw_line.get_slice("#", 0).strip_edges().replace("\t", " ")
		if line.begins_with("v ") or line.begins_with("vn "):
			records.append(" ".join(line.split(" ", false, 4).slice(0, 4)))
		elif line.begins_with("f "):
			var indices := PackedStringArray(["f"])
			var fields := line.split(" ", false)
			for i in range(1, fields.size()):
				var parts := fields[i].split("/", true, 3)
				var point := parts[0] if parts[0].is_valid_int() else "0"
				var normal := parts[2] if parts.size() > 2 and parts[2].is_valid_int() else ""
				indices.append(point if normal.is_empty() else point + "//" + normal)
			records.append(" ".join(indices))
	return "\n".join(records).to_utf8_buffer()


static func parse(data: PackedByteArray) -> Dictionary:
	if data.is_empty() or data.size() > MAX_BYTES:
		return {"error": FILE_SIZE_ERROR}
	var points := PackedVector3Array()
	var source_normals := PackedVector3Array()
	var corners := PackedInt32Array()
	var corner_normals := PackedVector3Array()
	var line_number := 0
	for raw_line in data.get_string_from_utf8().trim_prefix("\ufeff").split("\n"):
		line_number += 1
		var line := raw_line.get_slice("#", 0).strip_edges().replace("\t", " ")
		var fields := line.split(" ", false)
		if fields.is_empty():
			continue
		match fields[0]:
			"v", "vn":
				if fields.size() < 4 or not fields[1].is_valid_float() or not fields[2].is_valid_float() or not fields[3].is_valid_float():
					return {"error": "Invalid vertex or normal on line %d." % line_number}
				var value := Vector3(fields[1].to_float(), fields[2].to_float(), fields[3].to_float())
				if not value.is_finite() or value.abs().length_squared() > 1.0e16:
					return {"error": "Coordinates are out of range on line %d." % line_number}
				if fields[0] == "v":
					points.append(value)
				else:
					source_normals.append(value.normalized())
				if points.size() > MAX_VERTICES or source_normals.size() > MAX_VERTICES:
					return {"error": "The OBJ exceeds 50,000 vertices or normals."}
			"f":
				if fields.size() < 4 or fields.size() > 65:
					return {"error": "Faces need 3–64 corners (line %d)." % line_number}
				var indices := PackedInt32Array()
				var normals := PackedVector3Array()
				for i in range(1, fields.size()):
					var parts := fields[i].split("/")
					var point := _index(parts[0], points.size())
					if point < 0:
						return {"error": "Invalid face index on line %d." % line_number}
					indices.append(point)
					var normal := _index(parts[2], source_normals.size()) if parts.size() > 2 else -1
					normals.append(source_normals[normal] if normal >= 0 else Vector3.ZERO)
				var triangles := _triangulate(points, indices)
				if triangles.is_empty():
					return {"error": "Couldn’t triangulate the face on line %d." % line_number}
				if corners.size() + triangles.size() > MAX_TRIANGLES * 3:
					return {"error": "The OBJ exceeds 80,000 triangles."}
				for index in triangles:
					corners.append(indices[index])
					corner_normals.append(normals[index])
	if corners.is_empty():
		return {"error": "No usable faces found."}

	var used := {}
	var bounds := AABB(points[corners[0]], Vector3.ZERO)
	for index in corners:
		if not used.has(index):
			used[index] = true
			bounds = bounds.expand(points[index])
	var longest := bounds.size[bounds.size.max_axis_index()]
	if longest <= 0.000001:
		return {"error": "The OBJ has zero size."}
	var pivot := bounds.get_center()
	for index in used:
		points[index] = (points[index] - pivot) / longest
	var extents := bounds.size / longest
	return {"points": points, "corners": corners, "normals": corner_normals, "used": used.keys(), "extents": extents}


static func _index(raw: String, count: int) -> int:
	if not raw.is_valid_int():
		return -1
	var value := raw.to_int()
	var index := value - 1 if value > 0 else count + value
	return index if index >= 0 and index < count else -1


static func _triangulate(points: PackedVector3Array, indices: PackedInt32Array) -> PackedInt32Array:
	var origin := points[indices[0]]
	var normal := Vector3.ZERO
	for i in range(1, indices.size() - 1):
		normal += (points[indices[i]] - origin).cross(points[indices[i + 1]] - origin)
	if normal.length_squared() <= 1.0e-24:
		return PackedInt32Array()
	# Godot uses clockwise fronts. Keep the original OBJ winding when projecting n-gons.
	if indices.size() == 3:
		return PackedInt32Array([0, 2, 1])
	var polygon := PackedVector2Array()
	var axis := normal.abs().max_axis_index()
	for index in indices:
		var point := points[index] - origin
		polygon.append(Vector2(point[(axis + 1) % 3], point[(axis + 2) % 3]))
	var triangles := Geometry2D.triangulate_polygon(polygon)
	var flip := not Geometry2D.is_polygon_clockwise(polygon)
	if flip:
		for i in range(0, triangles.size(), 3):
			var corner := triangles[i + 1]
			triangles[i + 1] = triangles[i + 2]
			triangles[i + 2] = corner
	return triangles


static func make_mesh(model: Dictionary, dimensions: Vector3) -> ArrayMesh:
	var scale_by: Vector3 = dimensions / (model.extents as Vector3).maxf(0.000001)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var corners: PackedInt32Array = model.corners
	for i in range(0, corners.size(), 3):
		var a: Vector3 = model.points[corners[i]] * scale_by
		var b: Vector3 = model.points[corners[i + 1]] * scale_by
		var c: Vector3 = model.points[corners[i + 2]] * scale_by
		var face_normal := (c - a).cross(b - a).normalized()
		vertices.append(a)
		vertices.append(b)
		vertices.append(c)
		for j in 3:
			var normal: Vector3 = model.normals[i + j]
			normals.append((normal / scale_by).normalized() if normal != Vector3.ZERO else face_normal)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func make_shape(model: Dictionary, dimensions: Vector3, convex: bool) -> Shape3D:
	if convex:
		var scale_by: Vector3 = dimensions / (model.extents as Vector3).maxf(0.000001)
		var points := PackedVector3Array()
		for index in model.used:
			points.append(model.points[index] * scale_by)
		if _has_volume(points):
			var hull := ConvexPolygonShape3D.new()
			hull.points = points
			return hull
	var box := BoxShape3D.new()
	box.size = dimensions
	return box


static func _has_volume(points: PackedVector3Array) -> bool:
	var origin := points[0]
	var edge := Vector3.ZERO
	var normal := Vector3.ZERO
	for point in points:
		var delta := point - origin
		if edge == Vector3.ZERO:
			if delta.length_squared() > 0.00000001:
				edge = delta
		elif normal == Vector3.ZERO:
			var cross := edge.cross(delta)
			if cross.length_squared() > 0.000000000001:
				normal = cross.normalized()
		elif absf(normal.dot(delta)) > 0.0001:
			return true
	return false


static func file_label(source: String) -> String:
	var label := ""
	for character in source.left(120):
		var code: int = character.unicode_at(0)
		if code >= 32 and code != 127 and not (code >= 0x202a and code <= 0x202e) and not (code >= 0x2066 and code <= 0x2069):
			label += character
	label = label.strip_edges().left(64)
	return "Model.obj" if label.is_empty() else label
