extends Node3D
## Large noise-built landscape split into rebuildable chunks.
## Digging only regenerates the chunks touched by the shovel hit.

const STEP := 2.0
const CELLS_X := 64
const CELLS_Y := 28
const CELLS_Z := 64
const CHUNK_SIZE_X := 16
const CHUNK_SIZE_Y := 14
const CHUNK_SIZE_Z := 16
const CHUNKS_X := 4
const CHUNKS_Y := 2
const CHUNKS_Z := 4
const ORIGIN := Vector3(-64.0, -36.0, -64.0)

const CORNERS := [
	Vector3i(0, 0, 0), Vector3i(1, 0, 0),
	Vector3i(1, 0, 1), Vector3i(0, 0, 1),
	Vector3i(0, 1, 0), Vector3i(1, 1, 0),
	Vector3i(1, 1, 1), Vector3i(0, 1, 1)
]
const TETRAHEDRA := [
	[0, 5, 1, 6], [0, 1, 2, 6], [0, 2, 3, 6],
	[0, 3, 7, 6], [0, 7, 4, 6], [0, 4, 5, 6]
]
const TETRA_EDGES := [[0, 1], [0, 2], [0, 3], [1, 2], [1, 3], [2, 3]]

var height_noise := FastNoiseLite.new()
var detail_noise := FastNoiseLite.new()
var warp_noise := FastNoiseLite.new()
var tunnel_noise := FastNoiseLite.new()
var chamber_noise := FastNoiseLite.new()
var density_samples: Array = []
var vertices := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
var chunk_visuals: Dictionary = {}
var chunk_bodies: Dictionary = {}
var world_seed := 20261224


func generate(seed_value: int = 20261224) -> void:
	world_seed = seed_value
	_configure_noise()
	density_samples.clear()
	chunk_visuals.clear()
	chunk_bodies.clear()

	for x in range(CELLS_X + 1):
		var plane: Array = []
		for y in range(CELLS_Y + 1):
			var row: Array = []
			for z in range(CELLS_Z + 1):
				row.append(_density(_grid_position(x, y, z)))
			plane.append(row)
		density_samples.append(plane)

	for cx in range(CHUNKS_X):
		for cy in range(CHUNKS_Y):
			for cz in range(CHUNKS_Z):
				_build_chunk(Vector3i(cx, cy, cz))


func get_surface_height(x: float, z: float) -> float:
	return 2.0 + height_noise.get_noise_2d(x, z) * 5.0 + detail_noise.get_noise_2d(x, z) * 1.35


func dig_at(world_position: Vector3, radius: float = 2.6) -> bool:
	if density_samples.is_empty():
		return false

	var min_x := clampi(floori((world_position.x - radius - ORIGIN.x) / STEP), 0, CELLS_X)
	var max_x := clampi(ceili((world_position.x + radius - ORIGIN.x) / STEP), 0, CELLS_X)
	var min_y := clampi(floori((world_position.y - radius - ORIGIN.y) / STEP), 0, CELLS_Y)
	var max_y := clampi(ceili((world_position.y + radius - ORIGIN.y) / STEP), 0, CELLS_Y)
	var min_z := clampi(floori((world_position.z - radius - ORIGIN.z) / STEP), 0, CELLS_Z)
	var max_z := clampi(ceili((world_position.z + radius - ORIGIN.z) / STEP), 0, CELLS_Z)
	var changed := false
	var radius_squared := radius * radius

	for x in range(min_x, max_x + 1):
		for y in range(min_y, max_y + 1):
			for z in range(min_z, max_z + 1):
				var point := _grid_position(x, y, z)
				if point.distance_squared_to(world_position) <= radius_squared:
					density_samples[x][y][z] = -4.0
					changed = true

	if not changed:
		return false

	# Samples on chunk borders contribute to cells on both sides.
	var first_cx := clampi(floori(float(maxi(0, min_x - 1)) / float(CHUNK_SIZE_X)), 0, CHUNKS_X - 1)
	var last_cx := clampi(floori(float(mini(CELLS_X - 1, max_x)) / float(CHUNK_SIZE_X)), 0, CHUNKS_X - 1)
	var first_cy := clampi(floori(float(maxi(0, min_y - 1)) / float(CHUNK_SIZE_Y)), 0, CHUNKS_Y - 1)
	var last_cy := clampi(floori(float(mini(CELLS_Y - 1, max_y)) / float(CHUNK_SIZE_Y)), 0, CHUNKS_Y - 1)
	var first_cz := clampi(floori(float(maxi(0, min_z - 1)) / float(CHUNK_SIZE_Z)), 0, CHUNKS_Z - 1)
	var last_cz := clampi(floori(float(mini(CELLS_Z - 1, max_z)) / float(CHUNK_SIZE_Z)), 0, CHUNKS_Z - 1)

	for cx in range(first_cx, last_cx + 1):
		for cy in range(first_cy, last_cy + 1):
			for cz in range(first_cz, last_cz + 1):
				_build_chunk(Vector3i(cx, cy, cz))
	return true


func _configure_noise() -> void:
	height_noise.seed = world_seed
	height_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	height_noise.frequency = 0.018
	height_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	height_noise.fractal_octaves = 4
	height_noise.fractal_gain = 0.48

	detail_noise.seed = world_seed + 37
	detail_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	detail_noise.frequency = 0.052
	detail_noise.fractal_octaves = 3

	warp_noise.seed = world_seed + 73
	warp_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	warp_noise.frequency = 0.032
	warp_noise.fractal_octaves = 3

	tunnel_noise.seed = world_seed + 109
	tunnel_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	tunnel_noise.frequency = 0.052
	tunnel_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	tunnel_noise.fractal_octaves = 3

	chamber_noise.seed = world_seed + 151
	chamber_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	chamber_noise.frequency = 0.028
	chamber_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	chamber_noise.fractal_octaves = 3


func _grid_position(x: int, y: int, z: int) -> Vector3:
	return ORIGIN + Vector3(float(x), float(y), float(z)) * STEP


func _density(point: Vector3) -> float:
	var surface := get_surface_height(point.x, point.z)
	var density := surface - point.y

	# Main underground chamber and connected side rooms.
	if _inside_ellipsoid(point, Vector3(0.0, -10.0, 0.0), Vector3(21.0, 7.4, 20.0)):
		return -2.0
	if _inside_ellipsoid(point, Vector3(-31.0, -13.0, -18.0), Vector3(14.0, 7.0, 13.0)):
		return -2.0
	if _inside_ellipsoid(point, Vector3(29.0, -17.0, 18.0), Vector3(16.0, 8.0, 15.0)):
		return -2.0
	if _inside_ellipsoid(point, Vector3(-39.0, -22.0, 34.0), Vector3(10.0, 6.0, 12.0)):
		return -2.0

	if _inside_entrance_tunnel(point, surface):
		return -2.0

	# 3D noise warps a small, controlled cave network between the rooms.
	# This keeps the passages connected instead of swiss-cheesing the whole map.
	if point.y < surface - 3.2 and point.y > ORIGIN.y + 2.0:
		if _inside_winding_tunnel(point, Vector3(-10.0, -13.0, -8.0), Vector3(-31.0, -13.0, -18.0), 3.8, 17.0):
			return -1.8
		if _inside_winding_tunnel(point, Vector3(10.0, -14.0, 8.0), Vector3(29.0, -17.0, 18.0), 4.1, 43.0):
			return -1.8
		if _inside_winding_tunnel(point, Vector3(-8.0, -15.0, 9.0), Vector3(-39.0, -22.0, 34.0), 3.6, 79.0):
			return -1.8

	# Keep the outside edges and bottom as solid rock walls.
	if point.x <= ORIGIN.x + STEP or point.x >= -ORIGIN.x - STEP:
		density = maxf(density, 2.5)
	if point.z <= ORIGIN.z + STEP or point.z >= -ORIGIN.z - STEP:
		density = maxf(density, 2.5)
	if point.y <= ORIGIN.y + STEP:
		density = maxf(density, 2.5)
	return density


func _inside_winding_tunnel(point: Vector3, start: Vector3, finish: Vector3, radius: float, noise_offset: float) -> bool:
	var axis := finish - start
	var axis_length_squared := axis.length_squared()
	var t := clampf((point - start).dot(axis) / axis_length_squared, 0.0, 1.0)
	var center := start.lerp(finish, t)
	var curve_strength := sin(t * PI)

	var warp_x := warp_noise.get_noise_3d(center.x + noise_offset, center.y, center.z) * 2.3
	var warp_y := warp_noise.get_noise_3d(center.x, center.y + noise_offset, center.z) * 1.15
	var warp_z := warp_noise.get_noise_3d(center.x, center.y, center.z + noise_offset) * 2.3
	center += Vector3(warp_x, warp_y, warp_z) * curve_strength

	var wall_noise := tunnel_noise.get_noise_3d(point.x + noise_offset, point.y, point.z) * 0.45
	return point.distance_to(center) < radius + wall_noise


func _inside_ellipsoid(point: Vector3, center: Vector3, radius: Vector3) -> bool:
	var dx := (point.x - center.x) / radius.x
	var dy := (point.y - center.y) / radius.y
	var dz := (point.z - center.z) / radius.z
	return dx * dx + dy * dy + dz * dz < 1.0


func _inside_entrance_tunnel(point: Vector3, surface: float) -> bool:
	var depth := surface - point.y
	if depth < 0.0 or depth > 17.5:
		return false

	var t := clampf(depth / 17.5, 0.0, 1.0)
	var first_x := lerpf(-48.0, -5.0, t) + sin(depth * 0.11) * 2.0
	var first_z := lerpf(-43.0, -5.0, t) + cos(depth * 0.095) * 1.6
	if Vector2(point.x - first_x, point.z - first_z).length() < 4.3:
		return true

	var second_x := lerpf(48.0, 5.0, t) + sin(depth * 0.10) * 1.8
	var second_z := lerpf(44.0, 5.0, t) + cos(depth * 0.12) * 1.6
	return Vector2(point.x - second_x, point.z - second_z).length() < 4.5


func _build_chunk(chunk_index: Vector3i) -> void:
	_remove_chunk(chunk_index)
	vertices.clear()
	normals.clear()
	colors.clear()

	var start_x := chunk_index.x * CHUNK_SIZE_X
	var start_y := chunk_index.y * CHUNK_SIZE_Y
	var start_z := chunk_index.z * CHUNK_SIZE_Z
	var end_x := mini(start_x + CHUNK_SIZE_X, CELLS_X)
	var end_y := mini(start_y + CHUNK_SIZE_Y, CELLS_Y)
	var end_z := mini(start_z + CHUNK_SIZE_Z, CELLS_Z)

	for x in range(start_x, end_x):
		for y in range(start_y, end_y):
			for z in range(start_z, end_z):
				var cube_points: Array[Vector3] = []
				var cube_values: Array[float] = []
				for corner in CORNERS:
					var gx: int = x + corner.x
					var gy: int = y + corner.y
					var gz: int = z + corner.z
					cube_points.append(_grid_position(gx, gy, gz))
					cube_values.append(float(density_samples[gx][gy][gz]))
				for tetra in TETRAHEDRA:
					_polygonize_tetra(cube_points, cube_values, tetra)

	if vertices.is_empty():
		return

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	print("WORMING terrain chunk ", chunk_index, " vertices=", vertices.size(), " surfaces=", mesh.get_surface_count(), " first=", vertices[0])

	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.roughness = 0.96
	material.cull_mode = BaseMaterial3D.CULL_DISABLED

	var visual := MeshInstance3D.new()
	visual.name = "CaveChunk_%d_%d_%d" % [chunk_index.x, chunk_index.y, chunk_index.z]
	visual.mesh = mesh
	visual.material_override = material
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(visual)

	var body := StaticBody3D.new()
	body.name = "DiggableChunk_%d_%d_%d" % [chunk_index.x, chunk_index.y, chunk_index.z]
	body.collision_layer = 1
	body.collision_mask = 1
	body.set_meta("terrain_node", self)
	body.add_to_group("diggable_terrain")
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(vertices)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	add_child(body)

	chunk_visuals[chunk_index] = visual
	chunk_bodies[chunk_index] = body


func _remove_chunk(chunk_index: Vector3i) -> void:
	if chunk_visuals.has(chunk_index):
		var visual: Node = chunk_visuals[chunk_index]
		if is_instance_valid(visual):
			remove_child(visual)
			visual.queue_free()
		chunk_visuals.erase(chunk_index)
	if chunk_bodies.has(chunk_index):
		var body: Node = chunk_bodies[chunk_index]
		if is_instance_valid(body):
			remove_child(body)
			body.queue_free()
		chunk_bodies.erase(chunk_index)


func _polygonize_tetra(points: Array[Vector3], values: Array[float], tetra: Array) -> void:
	var intersections: Array[Vector3] = []
	var solid_center := Vector3.ZERO
	var air_center := Vector3.ZERO
	var solid_count := 0
	var air_count := 0

	for corner_index in tetra:
		var index: int = int(corner_index)
		if values[index] >= 0.0:
			solid_center += points[index]
			solid_count += 1
		else:
			air_center += points[index]
			air_count += 1

	if solid_count == 0 or air_count == 0:
		return
	solid_center /= float(solid_count)
	air_center /= float(air_count)
	var outward := (air_center - solid_center).normalized()

	for edge in TETRA_EDGES:
		var a_index: int = int(tetra[edge[0]])
		var b_index: int = int(tetra[edge[1]])
		var a_value: float = values[a_index]
		var b_value: float = values[b_index]
		if (a_value < 0.0 and b_value >= 0.0) or (b_value < 0.0 and a_value >= 0.0):
			var denominator := a_value - b_value
			var weight := 0.5 if is_zero_approx(denominator) else a_value / denominator
			intersections.append(points[a_index].lerp(points[b_index], weight))

	if intersections.size() < 3:
		return

	var center := Vector3.ZERO
	for point in intersections:
		center += point
	center /= float(intersections.size())
	var axis_u := (intersections[0] - center).normalized()
	var axis_v := outward.cross(axis_u).normalized()
	var ordered: Array[Dictionary] = []
	for point in intersections:
		var relative := point - center
		var angle := atan2(relative.dot(axis_v), relative.dot(axis_u))
		ordered.append({"point": point, "angle": angle})
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["angle"]) < float(b["angle"])
	)

	var first_point: Vector3 = ordered[0]["point"]
	for i in range(1, ordered.size() - 1):
		var point_b: Vector3 = ordered[i]["point"]
		var point_c: Vector3 = ordered[i + 1]["point"]
		_emit_triangle(first_point, point_b, point_c, outward)


func _emit_triangle(a: Vector3, b: Vector3, c: Vector3, outward: Vector3) -> void:
	var normal := (b - a).cross(c - a)
	if normal.length_squared() < 0.000001:
		return
	if normal.dot(outward) < 0.0:
		var swap := b
		b = c
		c = swap
		normal = -normal
	normal = normal.normalized()

	for point in [a, b, c]:
		vertices.append(point)
		normals.append(normal)
		var rock := Color(0.45, 0.41, 0.35)
		if point.y < -18.0:
			rock = Color(0.34, 0.35, 0.34)
		elif normal.y > 0.62:
			rock = Color(0.54, 0.46, 0.36)
		elif normal.y < -0.55:
			rock = Color(0.31, 0.32, 0.33)
		colors.append(rock)
