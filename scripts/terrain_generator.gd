extends Node3D
## Large noise-built landscape with a carved 3D cave network and diggable rock.
## Cave openings belong to the map volume, never to the worm rig.

const STEP := 2.0
const CELLS_X := 64
const CELLS_Y := 28
const CELLS_Z := 64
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
var terrain_visual: MeshInstance3D
var terrain_body: StaticBody3D
var world_seed := 20261224


func generate(seed_value: int = 20261224) -> void:
	world_seed = seed_value
	_configure_noise()
	vertices.clear()
	normals.clear()
	colors.clear()
	density_samples.clear()

	for x in range(CELLS_X + 1):
		var plane: Array = []
		for y in range(CELLS_Y + 1):
			var row: Array = []
			for z in range(CELLS_Z + 1):
				row.append(_density(_grid_position(x, y, z)))
			plane.append(row)
		density_samples.append(plane)

	_polygonize_volume()
	_build_mesh()


func get_surface_height(x: float, z: float) -> float:
	return 2.0 + height_noise.get_noise_2d(x, z) * 5.0 + detail_noise.get_noise_2d(x, z) * 1.35


func dig_at(world_position: Vector3, radius: float = 2.6) -> bool:
	if density_samples.is_empty():
		return false
	var min_x := clampi(int(floor((world_position.x - radius - ORIGIN.x) / STEP)), 0, CELLS_X)
	var max_x := clampi(int(ceil((world_position.x + radius - ORIGIN.x) / STEP)), 0, CELLS_X)
	var min_y := clampi(int(floor((world_position.y - radius - ORIGIN.y) / STEP)), 0, CELLS_Y)
	var max_y := clampi(int(ceil((world_position.y + radius - ORIGIN.y) / STEP)), 0, CELLS_Y)
	var min_z := clampi(int(floor((world_position.z - radius - ORIGIN.z) / STEP)), 0, CELLS_Z)
	var max_z := clampi(int(ceil((world_position.z + radius - ORIGIN.z) / STEP)), 0, CELLS_Z)
	var changed := false
	var radius_squared := radius * radius

	for x in range(min_x, max_x + 1):
		for y in range(min_y, max_y + 1):
			for z in range(min_z, max_z + 1):
				var point := _grid_position(x, y, z)
				if point.distance_squared_to(world_position) <= radius_squared:
					density_samples[x][y][z] = -4.0
					changed = true

	if changed:
		vertices.clear()
		normals.clear()
		colors.clear()
		_polygonize_volume()
		_build_mesh()
	return changed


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

	# Four connected, ellipsoid-shaped chambers create broad rooms with real
	# floors, ceilings and walls. The central room is the player start cavern.
	if _inside_ellipsoid(point, Vector3(0.0, -7.5, 0.0), Vector3(21.0, 10.0, 20.0)):
		return -2.0
	if _inside_ellipsoid(point, Vector3(-31.0, -13.0, -18.0), Vector3(14.0, 7.0, 13.0)):
		return -2.0
	if _inside_ellipsoid(point, Vector3(29.0, -17.0, 18.0), Vector3(16.0, 8.0, 15.0)):
		return -2.0
	if _inside_ellipsoid(point, Vector3(-39.0, -22.0, 34.0), Vector3(10.0, 6.0, 12.0)):
		return -2.0

	if _inside_entrance_tunnel(point, surface):
		return -2.0

	# Carve only below the terrain skin. A warped 3D field makes winding
	# passages; a second field opens larger caverns along that tunnel system.
	if point.y < surface - 3.2 and point.y > ORIGIN.y + 2.0:
		var warp_x := warp_noise.get_noise_3d(point.x, point.y, point.z) * 7.0
		var warp_z := warp_noise.get_noise_3d(point.x + 103.0, point.y - 47.0, point.z + 71.0) * 7.0
		var tunnel_value := tunnel_noise.get_noise_3d(point.x + warp_x, point.y * 0.92, point.z + warp_z)
		var chamber_value := chamber_noise.get_noise_3d(point.x - warp_z * 0.35, point.y, point.z + warp_x * 0.35)
		var connected_tunnel := absf(tunnel_value) < 0.085 and chamber_value > -0.42
		var large_pocket := chamber_value > 0.67
		if connected_tunnel or large_pocket:
			return -1.8

	# Close the volume edges so the playable region is surrounded by rock.
	if point.x <= ORIGIN.x + STEP or point.x >= -ORIGIN.x - STEP:
		density = maxf(density, 2.5)
	if point.z <= ORIGIN.z + STEP or point.z >= -ORIGIN.z - STEP:
		density = maxf(density, 2.5)
	if point.y <= ORIGIN.y + STEP:
		density = maxf(density, 2.5)
	return density


func _inside_ellipsoid(point: Vector3, center: Vector3, radius: Vector3) -> bool:
	var dx := (point.x - center.x) / radius.x
	var dy := (point.y - center.y) / radius.y
	var dz := (point.z - center.z) / radius.z
	return dx * dx + dy * dy + dz * dz < 1.0


func _inside_entrance_tunnel(point: Vector3, surface: float) -> bool:
	var depth := surface - point.y
	if depth < 0.0 or depth > 33.0:
		return false

	var t := clampf(depth / 33.0, 0.0, 1.0)
	var first_x := lerpf(-48.0, -19.0, t) + sin(depth * 0.11) * 2.5
	var first_z := lerpf(-43.0, -13.0, t) + cos(depth * 0.095) * 1.8
	if Vector2(point.x - first_x, point.z - first_z).length() < 4.3:
		return true

	var second_x := lerpf(48.0, 19.0, t) + sin(depth * 0.10) * 2.1
	var second_z := lerpf(44.0, 14.0, t) + cos(depth * 0.12) * 2.0
	return Vector2(point.x - second_x, point.z - second_z).length() < 4.5


func _polygonize_volume() -> void:
	for x in range(CELLS_X):
		for y in range(CELLS_Y):
			for z in range(CELLS_Z):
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

	for i in range(1, ordered.size() - 1):
		_emit_triangle(
			ordered[0]["point"],
			ordered[i]["point"],
			ordered[i + 1]["point"],
			outward
		)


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
		var rock := Color(0.28, 0.27, 0.25)
		if point.y < -18.0:
			rock = Color(0.19, 0.20, 0.20)
		elif normal.y > 0.62:
			rock = Color(0.36, 0.31, 0.25)
		elif normal.y < -0.55:
			rock = Color(0.16, 0.17, 0.18)
		colors.append(rock)


func _build_mesh() -> void:
	if vertices.is_empty():
		push_error("WORMING cave generator produced no terrain surface.")
		return

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.96
	material.cull_mode = BaseMaterial3D.CULL_DISABLED

	if terrain_visual != null:
		remove_child(terrain_visual)
		terrain_visual.queue_free()
	terrain_visual = MeshInstance3D.new()
	terrain_visual.name = "LargeNoise3D_CaveTerrain"
	terrain_visual.mesh = mesh
	terrain_visual.material_override = material
	terrain_visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(terrain_visual)

	if terrain_body != null:
		remove_child(terrain_body)
		terrain_body.queue_free()
	terrain_body = StaticBody3D.new()
	terrain_body.name = "DiggableRockCollision"
	terrain_body.collision_layer = 1
	terrain_body.collision_mask = 1
	terrain_body.set_meta("terrain_node", self)
	terrain_body.add_to_group("diggable_terrain")
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(vertices)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	terrain_body.add_child(collision)
	add_child(terrain_body)
