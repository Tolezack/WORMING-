extends Node3D
## Small marching-tetrahedra terrain volume. Surface height uses 2D noise;
## a second 3D noise field removes pockets and tunnels inside the solid.

const STEP := 2.0
const CELLS_X := 20
const CELLS_Y := 11
const CELLS_Z := 20
const ORIGIN := Vector3(-20.0, -10.0, -20.0)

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
var cave_noise := FastNoiseLite.new()
var vertices := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()


func generate(world_seed: int = 20261224) -> void:
	height_noise.seed = world_seed
	height_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	height_noise.frequency = 0.045
	height_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	height_noise.fractal_octaves = 4

	detail_noise.seed = world_seed + 31
	detail_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	detail_noise.frequency = 0.13
	detail_noise.fractal_octaves = 2

	cave_noise.seed = world_seed + 91
	cave_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	cave_noise.frequency = 0.085
	cave_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	cave_noise.fractal_octaves = 3

	var samples: Array = []
	for x in range(CELLS_X + 1):
		var plane: Array = []
		for y in range(CELLS_Y + 1):
			var row: Array = []
			for z in range(CELLS_Z + 1):
				var point := _grid_position(x, y, z)
				row.append(_density(point))
			plane.append(row)
		samples.append(plane)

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
					cube_values.append(float(samples[gx][gy][gz]))
				for tetra in TETRAHEDRA:
					_polygonize_tetra(cube_points, cube_values, tetra)

	_build_mesh()


func _grid_position(x: int, y: int, z: int) -> Vector3:
	return ORIGIN + Vector3(float(x), float(y), float(z)) * STEP


func _density(point: Vector3) -> float:
	var surface := 3.0
	surface += height_noise.get_noise_2d(point.x, point.z) * 3.0
	surface += detail_noise.get_noise_2d(point.x, point.z) * 0.55
	var solid_distance := surface - point.y
	var cave_value := cave_noise.get_noise_3d(point.x, point.y, point.z)
	var cave_distance := (0.34 - cave_value) * 8.5
	return minf(solid_distance, cave_distance)


func _polygonize_tetra(points: Array[Vector3], values: Array[float], tetra: Array) -> void:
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
		_emit_triangle(intersections[0], intersections[1], intersections[2])
	elif intersections.size() == 4:
		_emit_triangle(intersections[0], intersections[1], intersections[2])
		_emit_triangle(intersections[0], intersections[2], intersections[3])


func _emit_triangle(a: Vector3, b: Vector3, c: Vector3) -> void:
	var normal := (b - a).cross(c - a)
	if normal.length_squared() < 0.000001:
		return
	normal = normal.normalized()
	for point in [a, b, c]:
		vertices.append(point)
		normals.append(normal)
		var depth_color := Color(0.31, 0.22, 0.15)
		if point.y < -3.0:
			depth_color = Color(0.23, 0.20, 0.19)
		elif point.y > 2.0:
			depth_color = Color(0.37, 0.28, 0.18)
		colors.append(depth_color)


func _build_mesh() -> void:
	if vertices.is_empty():
		push_error("WORMING terrain generated no surface triangles.")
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
	material.roughness = 0.94
	material.cull_mode = BaseMaterial3D.CULL_DISABLED

	var visual := MeshInstance3D.new()
	visual.name = "Noise3D_Terrain"
	visual.mesh = mesh
	visual.material_override = material
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(visual)

	var body := StaticBody3D.new()
	body.name = "TerrainCollision"
	body.collision_layer = 1
	body.collision_mask = 1
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(vertices)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	add_child(body)
