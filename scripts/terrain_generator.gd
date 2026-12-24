extends Node3D
## Large destructible 3D-noise cavern world.
## The world is split into chunks so digging rebuilds only the affected area.

const STEP := 2.0
const CHUNKS_X := 8
const CHUNKS_Z := 8
const CELLS_PER_CHUNK := 10
const CELLS_Y := 12
const ORIGIN := Vector3(-80.0, -10.0, -80.0)
const CHUNK_WORLD_SIZE := float(CELLS_PER_CHUNK) * STEP

const TERRAIN_CHUNK_SCRIPT = preload("res://scripts/terrain_chunk.gd")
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
var cave_tunnel_noise := FastNoiseLite.new()
var cave_chamber_noise := FastNoiseLite.new()
var entrance_noise := FastNoiseLite.new()

var chunk_nodes: Dictionary = {}
var removed_spheres: Array[Vector4] = []
var terrain_material: StandardMaterial3D


func generate(world_seed: int = 20261224) -> void:
	_setup_noise(world_seed)
	terrain_material = StandardMaterial3D.new()
	terrain_material.vertex_color_use_as_albedo = true
	terrain_material.roughness = 0.96
	terrain_material.cull_mode = BaseMaterial3D.CULL_DISABLED

	for chunk_x in range(CHUNKS_X):
		for chunk_z in range(CHUNKS_Z):
			_build_chunk(chunk_x, chunk_z)


func _setup_noise(world_seed: int) -> void:
	height_noise.seed = world_seed
	height_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	height_noise.frequency = 0.022
	height_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	height_noise.fractal_octaves = 4
	height_noise.fractal_gain = 0.48

	detail_noise.seed = world_seed + 31
	detail_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	detail_noise.frequency = 0.075
	detail_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	detail_noise.fractal_octaves = 3

	cave_tunnel_noise.seed = world_seed + 91
	cave_tunnel_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	cave_tunnel_noise.frequency = 0.052
	cave_tunnel_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	cave_tunnel_noise.fractal_octaves = 3
	cave_tunnel_noise.fractal_gain = 0.55

	cave_chamber_noise.seed = world_seed + 173
	cave_chamber_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	cave_chamber_noise.frequency = 0.029
	cave_chamber_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	cave_chamber_noise.fractal_octaves = 2

	entrance_noise.seed = world_seed + 251
	entrance_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	entrance_noise.frequency = 0.026


func get_surface_height(x: float, z: float) -> float:
	return 5.5 + height_noise.get_noise_2d(x, z) * 3.6 + detail_noise.get_noise_2d(x, z) * 1.05


func _grid_position(gx: int, gy: int, gz: int) -> Vector3:
	return ORIGIN + Vector3(float(gx), float(gy), float(gz)) * STEP


func _density_at(point: Vector3) -> float:
	var surface_y := get_surface_height(point.x, point.z)
	var density := surface_y - point.y

	if point.y < surface_y - 1.0 and point.y > ORIGIN.y + 0.6:
		var tunnel_value := cave_tunnel_noise.get_noise_3d(point.x, point.y, point.z)
		var chamber_value := cave_chamber_noise.get_noise_3d(point.x, point.y, point.z)

		# Thin near-zero bands form winding 3D tunnels; high chamber values
		# widen selected areas into caverns.
		var tunnel_field := absf(tunnel_value) - 0.105
		var chamber_field := 0.49 - chamber_value
		var cave_field := minf(tunnel_field, chamber_field) * 7.5
		density = minf(density, cave_field)

		# Noise-driven entrances connect some underground systems to the surface.
		var entrance_value := entrance_noise.get_noise_2d(point.x, point.z)
		if entrance_value > 0.54:
			var shaft_field := (0.54 - entrance_value) * 10.0
			density = minf(density, shaft_field)

	for removed in removed_spheres:
		var center := Vector3(removed.x, removed.y, removed.z)
		var carve_distance := point.distance_to(center) - removed.w
		density = minf(density, carve_distance)

	return density


func dig(world_position: Vector3, radius: float = 2.6) -> void:
	var safe_radius := clampf(radius, 1.25, 5.0)
	removed_spheres.append(Vector4(
		world_position.x,
		world_position.y,
		world_position.z,
		safe_radius
	))

	# Only rebuild chunks touched by the dig sphere and its seam neighbors.
	var chunk_x := floori((world_position.x - ORIGIN.x) / CHUNK_WORLD_SIZE)
	var chunk_z := floori((world_position.z - ORIGIN.z) / CHUNK_WORLD_SIZE)
	for x in range(maxi(0, chunk_x - 1), mini(CHUNKS_X - 1, chunk_x + 1) + 1):
		for z in range(maxi(0, chunk_z - 1), mini(CHUNKS_Z - 1, chunk_z + 1) + 1):
			var chunk_origin := Vector3(
				ORIGIN.x + float(x) * CHUNK_WORLD_SIZE,
				ORIGIN.y,
				ORIGIN.z + float(z) * CHUNK_WORLD_SIZE
			)
			var nearest := Vector3(
				clampf(world_position.x, chunk_origin.x, chunk_origin.x + CHUNK_WORLD_SIZE),
				clampf(world_position.y, ORIGIN.y, ORIGIN.y + float(CELLS_Y) * STEP),
				clampf(world_position.z, chunk_origin.z, chunk_origin.z + CHUNK_WORLD_SIZE)
			)
			if nearest.distance_to(world_position) <= safe_radius + STEP:
				_build_chunk(x, z)


func _build_chunk(chunk_x: int, chunk_z: int) -> void:
	var key := Vector2i(chunk_x, chunk_z)
	var old_chunk = chunk_nodes.get(key)
	if is_instance_valid(old_chunk):
		old_chunk.queue_free()

	var chunk_origin := Vector3(
		ORIGIN.x + float(chunk_x) * CHUNK_WORLD_SIZE,
		ORIGIN.y,
		ORIGIN.z + float(chunk_z) * CHUNK_WORLD_SIZE
	)

	var samples: Array = []
	for x in range(CELLS_PER_CHUNK + 1):
		var plane: Array = []
		for y in range(CELLS_Y + 1):
			var row: Array[float] = []
			for z in range(CELLS_PER_CHUNK + 1):
				var point := _grid_position(
					chunk_x * CELLS_PER_CHUNK + x,
					y,
					chunk_z * CELLS_PER_CHUNK + z
				)
				row.append(_density_at(point))
			plane.append(row)
		samples.append(plane)

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()

	for x in range(CELLS_PER_CHUNK):
		for y in range(CELLS_Y):
			for z in range(CELLS_PER_CHUNK):
				var cube_points: Array[Vector3] = []
				var cube_values: Array[float] = []
				for corner in CORNERS:
					var gx: int = x + corner.x
					var gy: int = y + corner.y
					var gz: int = z + corner.z
					cube_points.append(_grid_position(
						chunk_x * CELLS_PER_CHUNK + gx,
						gy,
						chunk_z * CELLS_PER_CHUNK + gz
					))
					cube_values.append(float(samples[gx][gy][gz]))

				for tetra in TETRAHEDRA:
					_polygonize_tetra(
						cube_points,
						cube_values,
						tetra,
						chunk_origin,
						vertices,
						normals,
						colors
					)

	if vertices.is_empty():
		return

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, terrain_material)

	var chunk := StaticBody3D.new()
	chunk.set_script(TERRAIN_CHUNK_SCRIPT)
	chunk.set("generator", self)
	chunk.name = "CavernChunk_%02d_%02d" % [chunk_x, chunk_z]
	chunk.position = chunk_origin
	chunk.collision_layer = 1
	chunk.collision_mask = 1

	var visual := MeshInstance3D.new()
	visual.name = "TerrainMesh"
	visual.mesh = mesh
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	chunk.add_child(visual)

	var concave := ConcavePolygonShape3D.new()
	concave.set_faces(vertices)
	var collision := CollisionShape3D.new()
	collision.name = "TerrainCollision"
	collision.shape = concave
	chunk.add_child(collision)

	add_child(chunk)
	chunk_nodes[key] = chunk


func _polygonize_tetra(
	points: Array[Vector3],
	values: Array[float],
	tetra: Array,
	chunk_origin: Vector3,
	vertices: PackedVector3Array,
	normals: PackedVector3Array,
	colors: PackedColorArray
) -> void:
	var intersections: Array[Vector3] = []
	for edge in TETRA_EDGES:
		var a_index: int = tetra[edge[0]]
		var b_index: int = tetra[edge[1]]
		var a_value: float = values[a_index]
		var b_value: float = values[b_index]
		if (a_value < 0.0 and b_value >= 0.0) or (b_value < 0.0 and a_value >= 0.0):
			var denominator := a_value - b_value
			var weight := 0.5 if is_zero_approx(denominator) else a_value / denominator
			intersections.append(points[a_index].lerp(points[b_index], weight))

	if intersections.size() == 3:
		_emit_triangle(intersections[0], intersections[1], intersections[2], chunk_origin, vertices, normals, colors)
	elif intersections.size() == 4:
		_emit_triangle(intersections[0], intersections[1], intersections[2], chunk_origin, vertices, normals, colors)
		_emit_triangle(intersections[0], intersections[2], intersections[3], chunk_origin, vertices, normals, colors)


func _emit_triangle(
	a: Vector3,
	b: Vector3,
	c: Vector3,
	chunk_origin: Vector3,
	vertices: PackedVector3Array,
	normals: PackedVector3Array,
	colors: PackedColorArray
) -> void:
	var normal := (b - a).cross(c - a)
	if normal.length_squared() < 0.000001:
		return
	normal = normal.normalized()

	vertices.append(a - chunk_origin)
	vertices.append(b - chunk_origin)
	vertices.append(c - chunk_origin)
	normals.append(normal)
	normals.append(normal)
	normals.append(normal)
	colors.append(_surface_color(a))
	colors.append(_surface_color(b))
	colors.append(_surface_color(c))


func _surface_color(world_point: Vector3) -> Color:
	var depth: float = get_surface_height(world_point.x, world_point.z) - world_point.y
	if world_point.y < -6.0:
		return Color(0.19, 0.20, 0.22)
	if depth > 6.0:
		return Color(0.25, 0.23, 0.22)
	if depth > 1.8:
		return Color(0.39, 0.27, 0.17)
	return Color(0.31, 0.42, 0.22)
