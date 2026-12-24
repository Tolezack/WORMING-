extends Node3D
## Chunk-streamed, destructible terrain with a solid surface and deep 3D-noise caves.
## The upper soil layer is protected from random cave noise so the player can walk.

const STEP := 2.0
const CHUNKS_X := 8
const CHUNKS_Z := 8
const CELLS_PER_CHUNK := 10
const CELLS_Y := 24
const ORIGIN := Vector3(-80.0, -36.0, -80.0)
const CHUNK_WORLD_SIZE := float(CELLS_PER_CHUNK) * STEP
const LOAD_RADIUS := 2
const UNLOAD_RADIUS := 3
const SPAWN_CAVE_CENTER := Vector2(6.0, 6.0)
const SPAWN_CAVE_DEPTH := 12.5
const SPAWN_CAVE_HALF_WIDTH := 5.5
const SPAWN_CAVE_HALF_HEIGHT := 3.6
const SPAWN_CAVE_FLOOR_DEPTH := 1.7
const SPAWN_TUNNEL_LENGTH := 24.0
const SPAWN_TUNNEL_RADIUS := 1.65
const SPAWN_SAFE_RADIUS := 16.0
const CAVE_START_DEPTH := 9.0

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

var height_noise := FastNoiseLite.new()
var detail_noise := FastNoiseLite.new()
var cave_tunnel_noise := FastNoiseLite.new()
var cave_cross_noise := FastNoiseLite.new()
var cave_chamber_noise := FastNoiseLite.new()

var chunk_nodes: Dictionary = {}
var removed_spheres: Array[Vector4] = []
var pending_chunks: Array[Vector2i] = []
var pending_rebuilds: Array[Vector2i] = []
var rebuild_batch_scheduled := false
var last_focus_chunk := Vector2i(-999, -999)
var focus_position := Vector3.ZERO
var terrain_material: StandardMaterial3D


func generate(world_seed: int = 20261224) -> void:
	_setup_noise(world_seed)
	terrain_material = StandardMaterial3D.new()
	terrain_material.vertex_color_use_as_albedo = true
	terrain_material.roughness = 0.96
	terrain_material.cull_mode = BaseMaterial3D.CULL_BACK


func _process(_delta: float) -> void:
	if pending_chunks.is_empty():
		return
	var key: Vector2i = pending_chunks.pop_front()
	if not chunk_nodes.has(key):
		_build_chunk(key.x, key.y)


func set_focus(world_position: Vector3) -> void:
	focus_position = world_position
	var focus_chunk := _world_to_chunk(world_position)
	if focus_chunk == last_focus_chunk:
		return
	last_focus_chunk = focus_chunk

	# Discard queued chunks that are no longer near the player's new position.
	for pending_index in range(pending_chunks.size() - 1, -1, -1):
		var queued_key: Vector2i = pending_chunks[pending_index]
		if abs(queued_key.x - focus_chunk.x) > LOAD_RADIUS or abs(queued_key.y - focus_chunk.y) > LOAD_RADIUS:
			pending_chunks.remove_at(pending_index)

	# Keep only chunks near the player; old far chunks are unloaded.
	for key_variant in chunk_nodes.keys():
		var key: Vector2i = key_variant
		if abs(key.x - focus_chunk.x) > UNLOAD_RADIUS or abs(key.y - focus_chunk.y) > UNLOAD_RADIUS:
			var old_chunk = chunk_nodes[key]
			if is_instance_valid(old_chunk):
				remove_child(old_chunk)
				old_chunk.queue_free()
			chunk_nodes.erase(key)

	for x in range(maxi(0, focus_chunk.x - LOAD_RADIUS), mini(CHUNKS_X - 1, focus_chunk.x + LOAD_RADIUS) + 1):
		for z in range(maxi(0, focus_chunk.y - LOAD_RADIUS), mini(CHUNKS_Z - 1, focus_chunk.y + LOAD_RADIUS) + 1):
			var key := Vector2i(x, z)
			if not chunk_nodes.has(key) and not pending_chunks.has(key):
				pending_chunks.append(key)

	# Build the player's current ground chunk immediately, before physics starts.
	if not chunk_nodes.has(focus_chunk) and focus_chunk.x >= 0 and focus_chunk.x < CHUNKS_X and focus_chunk.y >= 0 and focus_chunk.y < CHUNKS_Z:
		pending_chunks.erase(focus_chunk)
		_build_chunk(focus_chunk.x, focus_chunk.y)


func _world_to_chunk(world_position: Vector3) -> Vector2i:
	return Vector2i(
		floori((world_position.x - ORIGIN.x) / CHUNK_WORLD_SIZE),
		floori((world_position.z - ORIGIN.z) / CHUNK_WORLD_SIZE)
	)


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
	cave_tunnel_noise.frequency = 0.034
	cave_tunnel_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	cave_tunnel_noise.fractal_octaves = 2

	cave_cross_noise.seed = world_seed + 157
	cave_cross_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	cave_cross_noise.frequency = 0.041
	cave_cross_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	cave_cross_noise.fractal_octaves = 2

	cave_chamber_noise.seed = world_seed + 223
	cave_chamber_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	cave_chamber_noise.frequency = 0.018
	cave_chamber_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	cave_chamber_noise.fractal_octaves = 2


func get_surface_height(x: float, z: float) -> float:
	return 5.5 + height_noise.get_noise_2d(x, z) * 3.6 + detail_noise.get_noise_2d(x, z) * 1.05


func get_spawn_cave_center(x: float, z: float) -> Vector3:
	return Vector3(x, get_surface_height(x, z) - SPAWN_CAVE_DEPTH, z)


func get_spawn_cave_floor_y(x: float, z: float) -> float:
	return get_spawn_cave_center(x, z).y - SPAWN_CAVE_FLOOR_DEPTH


func get_spawn_position(x: float, z: float) -> Vector3:
	return Vector3(x, get_spawn_cave_floor_y(x, z) + 0.18, z)


func _grid_position(gx: int, gy: int, gz: int) -> Vector3:
	return ORIGIN + Vector3(float(gx), float(gy), float(gz)) * STEP


func _density_at(point: Vector3) -> float:
	var surface_y: float = get_surface_height(point.x, point.z)
	var density: float = surface_y - point.y
	var cover_depth: float = surface_y - point.y

	# Carve a real starter chamber beneath the surface. The player is
	# spawned on its floor, not above ground or inside solid rock.
	var spawn_center := get_spawn_cave_center(SPAWN_CAVE_CENTER.x, SPAWN_CAVE_CENTER.y)
	var chamber_local := Vector3(
		(point.x - spawn_center.x) / SPAWN_CAVE_HALF_WIDTH,
		(point.y - spawn_center.y) / SPAWN_CAVE_HALF_HEIGHT,
		(point.z - spawn_center.z) / SPAWN_CAVE_HALF_WIDTH
	)
	var ellipsoid_field := (chamber_local.length() - 1.0) * SPAWN_CAVE_HALF_HEIGHT
	var floor_field := get_spawn_cave_floor_y(SPAWN_CAVE_CENTER.x, SPAWN_CAVE_CENTER.y) - point.y
	var chamber_field := maxf(ellipsoid_field, floor_field)
	density = minf(density, chamber_field)

	# A short tunnel leaves the starter chamber and leads toward the natural
	# cave region, while remaining wide enough for the player to move through.
	var tunnel_start_x := spawn_center.x + SPAWN_CAVE_HALF_WIDTH * 0.72
	var tunnel_end_x := spawn_center.x + SPAWN_TUNNEL_LENGTH
	if point.x >= tunnel_start_x and point.x <= tunnel_end_x:
		var nearest_tunnel_x := clampf(point.x, tunnel_start_x, tunnel_end_x)
		var tunnel_center := Vector3(nearest_tunnel_x, spawn_center.y, spawn_center.z)
		var tunnel_field := point.distance_to(tunnel_center) - SPAWN_TUNNEL_RADIUS
		density = minf(density, tunnel_field)

	# Natural 3D-noise caves begin deep below ground and stay outside the
	# protected starter area; the chamber and its exit are explicit geometry.
	var spawn_distance := Vector2(
		point.x - SPAWN_CAVE_CENTER.x,
		point.z - SPAWN_CAVE_CENTER.y
	).length()
	if (
		cover_depth > CAVE_START_DEPTH
		and point.y > ORIGIN.y + 4.0
		and spawn_distance > SPAWN_SAFE_RADIUS
	):
		var tunnel_a: float = cave_tunnel_noise.get_noise_3d(point.x, point.y, point.z)
		var tunnel_b: float = cave_cross_noise.get_noise_3d(point.x, point.y, point.z)
		var chamber_value: float = cave_chamber_noise.get_noise_3d(point.x, point.y, point.z)

		# Chamber noise widens existing tunnel paths; it no longer creates
		# isolated air pockets disconnected from the cave network.
		var chamber_strength := clampf((chamber_value - 0.05) / 0.80, 0.0, 1.0)
		var tunnel_width := lerpf(0.12, 0.19, chamber_strength)
		var cave_field: float = (maxf(absf(tunnel_a), absf(tunnel_b)) - tunnel_width) * 10.0
		density = minf(density, cave_field)

	# Digging is a separate local subtraction and never changes the solid
	# surface elsewhere in the map.
	for removed in removed_spheres:
		var center := Vector3(removed.x, removed.y, removed.z)
		var carve_distance: float = point.distance_to(center) - removed.w
		density = minf(density, carve_distance)

	return density


func dig(world_position: Vector3, radius: float = 2.6) -> void:
	var safe_radius: float = clampf(radius, 1.25, 5.0)
	removed_spheres.append(Vector4(world_position.x, world_position.y, world_position.z, safe_radius))

	var chunk_x := floori((world_position.x - ORIGIN.x) / CHUNK_WORLD_SIZE)
	var chunk_z := floori((world_position.z - ORIGIN.z) / CHUNK_WORLD_SIZE)
	for x in range(maxi(0, chunk_x - 1), mini(CHUNKS_X - 1, chunk_x + 1) + 1):
		for z in range(maxi(0, chunk_z - 1), mini(CHUNKS_Z - 1, chunk_z + 1) + 1):
			var key := Vector2i(x, z)
			if not chunk_nodes.has(key):
				continue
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
				if not pending_rebuilds.has(key):
					pending_rebuilds.append(key)

	if not pending_rebuilds.is_empty() and not rebuild_batch_scheduled:
		rebuild_batch_scheduled = true
		call_deferred("_apply_pending_rebuilds")


func _apply_pending_rebuilds() -> void:
	rebuild_batch_scheduled = false
	var chunks_to_rebuild := pending_rebuilds.duplicate()
	pending_rebuilds.clear()

	# Chunk colliders are replaced while outside the physics callback. This
	# prevents a half-updated physics space when the player digs while moving.
	for key in chunks_to_rebuild:
		if chunk_nodes.has(key):
			_build_chunk(key.x, key.y)

	# If an edited wall intersects a player capsule, let the player relocate
	# to the nearest free point instead of remaining embedded in terrain.
	for player_node in get_tree().get_nodes_in_group("terrain_players"):
		if is_instance_valid(player_node) and player_node.has_method("recover_from_terrain_edit"):
			player_node.call_deferred("recover_from_terrain_edit")

	if not pending_rebuilds.is_empty() and not rebuild_batch_scheduled:
		rebuild_batch_scheduled = true
		call_deferred("_apply_pending_rebuilds")


func _surface_intersects_dig(world_x: float, world_z: float, surface_y: float, removed: Vector4) -> bool:
	var dx := world_x - removed.x
	var dy := surface_y - removed.y
	var dz := world_z - removed.z
	return dx * dx + dy * dy + dz * dz <= removed.w * removed.w


func _build_chunk(chunk_x: int, chunk_z: int) -> void:
	var key := Vector2i(chunk_x, chunk_z)
	var old_chunk = chunk_nodes.get(key)
	if is_instance_valid(old_chunk):
		remove_child(old_chunk)
		old_chunk.free()
	chunk_nodes.erase(key)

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
					_polygonize_tetra(cube_points, cube_values, tetra, chunk_origin, vertices, normals, colors)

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

	# Keep only underground triangles in the concave collider.
	# The top surface is handled by the heightfield below; colliding both
	# representations at once creates a snagging duplicate surface.
	var cave_faces := PackedVector3Array()
	for vertex_index in range(0, vertices.size(), 3):
		var world_a: Vector3 = vertices[vertex_index] + chunk_origin
		var world_b: Vector3 = vertices[vertex_index + 1] + chunk_origin
		var world_c: Vector3 = vertices[vertex_index + 2] + chunk_origin
		var center := (world_a + world_b + world_c) / 3.0
		var depth: float = get_surface_height(center.x, center.z) - center.y
		if depth > 1.25:
			# Physics face normals must point from solid rock into cave air.
			# Rendering uses the opposite geometric winding convention.
			cave_faces.append(vertices[vertex_index])
			cave_faces.append(vertices[vertex_index + 2])
			cave_faces.append(vertices[vertex_index + 1])

	if not cave_faces.is_empty():
		var concave := ConcavePolygonShape3D.new()
		concave.backface_collision = true
		concave.set_faces(cave_faces)
		var collision := CollisionShape3D.new()
		collision.name = "UndergroundCaveCollision"
		collision.shape = concave
		chunk.add_child(collision)

	# Stable walkable ground: a 1-unit heightfield is layered over the
	# volumetric mesh. NAN vertices are removed when the player digs.
	var height_map := HeightMapShape3D.new()
	height_map.map_width = CELLS_PER_CHUNK * 2 + 1
	height_map.map_depth = CELLS_PER_CHUNK * 2 + 1
	var height_data := PackedFloat32Array()
	for map_z in range(height_map.map_depth):
		for map_x in range(height_map.map_width):
			var world_x: float = chunk_origin.x + float(map_x)
			var world_z: float = chunk_origin.z + float(map_z)
			var surface_height: float = get_surface_height(world_x, world_z)
			var is_dug := false
			for removed in removed_spheres:
				if _surface_intersects_dig(world_x, world_z, surface_height, removed):
					is_dug = true
					break
			if is_dug:
				height_data.append(NAN)
			else:
				height_data.append(surface_height - chunk_origin.y)
	height_map.map_data = height_data

	var walk_collision := CollisionShape3D.new()
	walk_collision.name = "SurfaceWalkCollision"
	walk_collision.shape = height_map
	walk_collision.position = Vector3(
		CHUNK_WORLD_SIZE * 0.5,
		0.0,
		CHUNK_WORLD_SIZE * 0.5
	)
	chunk.add_child(walk_collision)

	_add_spawn_cavern_floor_collision(chunk, chunk_origin)

	add_child(chunk)
	chunk_nodes[key] = chunk


func _add_spawn_cavern_floor_collision(chunk: StaticBody3D, chunk_origin: Vector3) -> void:
	var center := get_spawn_cave_center(SPAWN_CAVE_CENTER.x, SPAWN_CAVE_CENTER.y)
	if (
		center.x < chunk_origin.x
		or center.x > chunk_origin.x + CHUNK_WORLD_SIZE
		or center.z < chunk_origin.z
		or center.z > chunk_origin.z + CHUNK_WORLD_SIZE
	):
		return

	# The marching-tetrahedra cave shell is visual and supplies the walls.
	# A heightmap patch gives the small starter room a dependable walkable
	# floor, and its samples are removed by the same 3D dig spheres.
	var floor_y := get_spawn_cave_floor_y(SPAWN_CAVE_CENTER.x, SPAWN_CAVE_CENTER.y)
	var floor_radius := SPAWN_CAVE_HALF_WIDTH * sqrt(
		1.0 - pow(SPAWN_CAVE_FLOOR_DEPTH / SPAWN_CAVE_HALF_HEIGHT, 2.0)
	) - 0.15
	var floor_map := HeightMapShape3D.new()
	floor_map.map_width = 11
	floor_map.map_depth = 11
	var floor_data := PackedFloat32Array()

	for map_z in range(floor_map.map_depth):
		for map_x in range(floor_map.map_width):
			var world_x := center.x + float(map_x - 5)
			var world_z := center.z + float(map_z - 5)
			var inside_floor := Vector2(world_x - center.x, world_z - center.z).length() <= floor_radius
			var is_dug := false
			if inside_floor:
				for removed in removed_spheres:
					if _surface_intersects_dig(world_x, world_z, floor_y, removed):
						is_dug = true
						break
			if inside_floor and not is_dug:
				floor_data.append(floor_y - chunk_origin.y)
			else:
				floor_data.append(NAN)

	floor_map.map_data = floor_data
	var floor_collision := CollisionShape3D.new()
	floor_collision.name = "StarterCavernFloorCollision"
	floor_collision.shape = floor_map
	floor_collision.position = Vector3(
		center.x - chunk_origin.x,
		0.0,
		center.z - chunk_origin.z
	)
	chunk.add_child(floor_collision)


func _polygonize_tetra(
	points: Array[Vector3],
	values: Array[float],
	tetra: Array,
	chunk_origin: Vector3,
	vertices: PackedVector3Array,
	normals: PackedVector3Array,
	colors: PackedColorArray
) -> void:
	var inside_ids: Array[int] = []
	var outside_ids: Array[int] = []
	var inside_center := Vector3.ZERO
	var outside_center := Vector3.ZERO

	for local_index in range(4):
		var point_index: int = tetra[local_index]
		if values[point_index] >= 0.0:
			inside_ids.append(point_index)
			inside_center += points[point_index]
		else:
			outside_ids.append(point_index)
			outside_center += points[point_index]

	if inside_ids.is_empty() or outside_ids.is_empty():
		return

	inside_center /= float(inside_ids.size())
	outside_center /= float(outside_ids.size())
	var outward_direction := (outside_center - inside_center).normalized()

	if inside_ids.size() == 1:
		var i: int = inside_ids[0]
		var p0 := _edge_intersection(points[i], points[outside_ids[0]], values[i], values[outside_ids[0]])
		var p1 := _edge_intersection(points[i], points[outside_ids[1]], values[i], values[outside_ids[1]])
		var p2 := _edge_intersection(points[i], points[outside_ids[2]], values[i], values[outside_ids[2]])
		_emit_triangle(p0, p1, p2, outward_direction, chunk_origin, vertices, normals, colors)
	elif outside_ids.size() == 1:
		var o: int = outside_ids[0]
		var p0 := _edge_intersection(points[o], points[inside_ids[0]], values[o], values[inside_ids[0]])
		var p1 := _edge_intersection(points[o], points[inside_ids[1]], values[o], values[inside_ids[1]])
		var p2 := _edge_intersection(points[o], points[inside_ids[2]], values[o], values[inside_ids[2]])
		_emit_triangle(p0, p1, p2, outward_direction, chunk_origin, vertices, normals, colors)
	else:
		var i0: int = inside_ids[0]
		var i1: int = inside_ids[1]
		var o0: int = outside_ids[0]
		var o1: int = outside_ids[1]
		var p00 := _edge_intersection(points[i0], points[o0], values[i0], values[o0])
		var p01 := _edge_intersection(points[i0], points[o1], values[i0], values[o1])
		var p10 := _edge_intersection(points[i1], points[o0], values[i1], values[o0])
		var p11 := _edge_intersection(points[i1], points[o1], values[i1], values[o1])
		_emit_triangle(p00, p01, p11, outward_direction, chunk_origin, vertices, normals, colors)
		_emit_triangle(p00, p11, p10, outward_direction, chunk_origin, vertices, normals, colors)


func _edge_intersection(a: Vector3, b: Vector3, value_a: float, value_b: float) -> Vector3:
	var denominator: float = value_a - value_b
	var weight: float = 0.5 if is_zero_approx(denominator) else value_a / denominator
	return a.lerp(b, clampf(weight, 0.0, 1.0))


func _emit_triangle(
	a: Vector3,
	b: Vector3,
	c: Vector3,
	outward_direction: Vector3,
	chunk_origin: Vector3,
	vertices: PackedVector3Array,
	normals: PackedVector3Array,
	colors: PackedColorArray
) -> void:
	var geometric_normal := (b - a).cross(c - a)
	if geometric_normal.length_squared() < 0.000001:
		return

	# Godot's front-facing triangle order is clockwise. The geometric cross
	# product therefore points opposite to the visible-side normal.
	if geometric_normal.dot(outward_direction) > 0.0:
		var swap_point := b
		b = c
		c = swap_point
		geometric_normal = -geometric_normal

	var outward_normal := -geometric_normal.normalized()
	vertices.append(a - chunk_origin)
	vertices.append(b - chunk_origin)
	vertices.append(c - chunk_origin)
	normals.append(outward_normal)
	normals.append(outward_normal)
	normals.append(outward_normal)
	colors.append(_surface_color(a))
	colors.append(_surface_color(b))
	colors.append(_surface_color(c))


func _surface_color(world_point: Vector3) -> Color:
	var depth: float = get_surface_height(world_point.x, world_point.z) - world_point.y
	if world_point.y < -18.0:
		return Color(0.19, 0.20, 0.22)
	if depth > 16.0:
		return Color(0.25, 0.23, 0.22)
	if depth > 1.8:
		return Color(0.39, 0.27, 0.17)
	return Color(0.31, 0.42, 0.22)
