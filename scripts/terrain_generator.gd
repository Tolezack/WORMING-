extends Node3D
## Chunk-streamed, fully subterranean and destructible 3D-noise cave volume.
## The playable world is enclosed by rock; there is no outdoor surface plane.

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
const SPAWN_CAVE_HEIGHT := -10.0
const SPAWN_CAVE_HALF_WIDTH := 5.5
const SPAWN_CAVE_HALF_HEIGHT := 3.6
const SPAWN_CAVE_FLOOR_DEPTH := 1.7
const SPAWN_TUNNEL_LENGTH := 24.0
const SPAWN_TUNNEL_RADIUS := 1.65
const SPAWN_SAFE_RADIUS := 16.0
const WORLD_WIDTH := float(CHUNKS_X) * CHUNK_WORLD_SIZE
const WORLD_DEPTH := float(CHUNKS_Z) * CHUNK_WORLD_SIZE
const WORLD_BOTTOM := ORIGIN.y
const WORLD_TOP := ORIGIN.y + float(CELLS_Y) * STEP
const WORLD_EDGE_MARGIN := 6.0
const MAX_LOCAL_DIG_SPHERES := 24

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

var cave_tunnel_noise := FastNoiseLite.new()
var cave_cross_noise := FastNoiseLite.new()
var cave_chamber_noise := FastNoiseLite.new()

var chunk_nodes: Dictionary = {}
var removed_by_chunk: Dictionary = {}
var pending_chunks: Array[Vector2i] = []
var pending_rebuilds: Array[Vector2i] = []
var last_focus_chunk := Vector2i(-999, -999)
var focus_position := Vector3.ZERO
var terrain_material: StandardMaterial3D
var world_bounds_body: StaticBody3D


func generate(world_seed: int = 20261224) -> void:
	_setup_noise(world_seed)
	terrain_material = StandardMaterial3D.new()
	terrain_material.albedo_texture = _make_rock_texture()
	terrain_material.albedo_color = Color(0.88, 0.85, 0.78, 1.0)
	terrain_material.vertex_color_use_as_albedo = true
	terrain_material.roughness = 0.94
	terrain_material.cull_mode = BaseMaterial3D.CULL_BACK
	terrain_material.uv1_triplanar = true
	terrain_material.uv1_world_triplanar = true
	terrain_material.uv1_scale = Vector3(0.28, 0.28, 0.28)
	terrain_material.uv1_triplanar_sharpness = 4.0
	terrain_material.texture_repeat = true
	terrain_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_create_indestructible_world_bounds()


func _process(_delta: float) -> void:
	# Rebuild at most one edited chunk per frame. Holding the dig button can
	# no longer rebuild several full 3D meshes in the same frame.
	if not pending_rebuilds.is_empty():
		var rebuild_key: Vector2i = pending_rebuilds.pop_front()
		if chunk_nodes.has(rebuild_key):
			_build_chunk(rebuild_key.x, rebuild_key.y)
		if pending_rebuilds.is_empty():
			_recover_players_after_edit()
		return

	if pending_chunks.is_empty():
		return
	var key: Vector2i = pending_chunks.pop_front()
	if not chunk_nodes.has(key):
		_build_chunk(key.x, key.y)


func _recover_players_after_edit() -> void:
	for player_node in get_tree().get_nodes_in_group("terrain_players"):
		if is_instance_valid(player_node) and player_node.has_method("recover_from_terrain_edit"):
			player_node.call_deferred("recover_from_terrain_edit")


func _create_indestructible_world_bounds() -> void:
	if is_instance_valid(world_bounds_body):
		return

	# These six solid boxes sit inside the outer rock band. They are separate
	# from the editable cave mesh, so even a malformed dig cannot open an exit.
	world_bounds_body = StaticBody3D.new()
	world_bounds_body.name = "IndestructibleWorldBounds"
	world_bounds_body.collision_layer = 1
	world_bounds_body.collision_mask = 1
	var thickness := 1.2
	var center_x := ORIGIN.x + WORLD_WIDTH * 0.5
	var center_z := ORIGIN.z + WORLD_DEPTH * 0.5
	var center_y := (WORLD_BOTTOM + WORLD_TOP) * 0.5
	var vertical_span := WORLD_TOP - WORLD_BOTTOM + thickness * 2.0
	var horizontal_x := WORLD_WIDTH + thickness * 2.0
	var horizontal_z := WORLD_DEPTH + thickness * 2.0

	_add_world_bound_box(
		"WestBoundary",
		Vector3(thickness, vertical_span, horizontal_z),
		Vector3(ORIGIN.x + WORLD_EDGE_MARGIN, center_y, center_z)
	)
	_add_world_bound_box(
		"EastBoundary",
		Vector3(thickness, vertical_span, horizontal_z),
		Vector3(ORIGIN.x + WORLD_WIDTH - WORLD_EDGE_MARGIN, center_y, center_z)
	)
	_add_world_bound_box(
		"NorthBoundary",
		Vector3(horizontal_x, vertical_span, thickness),
		Vector3(center_x, center_y, ORIGIN.z + WORLD_EDGE_MARGIN)
	)
	_add_world_bound_box(
		"SouthBoundary",
		Vector3(horizontal_x, vertical_span, thickness),
		Vector3(center_x, center_y, ORIGIN.z + WORLD_DEPTH - WORLD_EDGE_MARGIN)
	)
	_add_world_bound_box(
		"LowerBoundary",
		Vector3(horizontal_x, thickness, horizontal_z),
		Vector3(center_x, WORLD_BOTTOM + WORLD_EDGE_MARGIN, center_z)
	)
	_add_world_bound_box(
		"UpperBoundary",
		Vector3(horizontal_x, thickness, horizontal_z),
		Vector3(center_x, WORLD_TOP - WORLD_EDGE_MARGIN, center_z)
	)
	add_child(world_bounds_body)


func _add_world_bound_box(box_name: String, box_size: Vector3, box_position: Vector3) -> void:
	var shape := BoxShape3D.new()
	shape.size = box_size
	var collision := CollisionShape3D.new()
	collision.name = box_name
	collision.shape = shape
	collision.position = box_position
	world_bounds_body.add_child(collision)


func _make_rock_texture() -> Texture2D:
	# A small seamless rock tile generated once and projected in world-space
	# triplanar mode so adjacent chunks have no visible texture seams.
	const TEXTURE_SIZE := 128
	var image := Image.create(TEXTURE_SIZE, TEXTURE_SIZE, false, Image.FORMAT_RGB8)

	for y in range(TEXTURE_SIZE):
		for x in range(TEXTURE_SIZE):
			var u := float(x) / float(TEXTURE_SIZE)
			var v := float(y) / float(TEXTURE_SIZE)
			var broad := (
				sin(TAU * (u * 3.0 + sin(TAU * v * 2.0) * 0.16)) * 0.5
				+ cos(TAU * (v * 3.0 + sin(TAU * u * 2.0) * 0.14)) * 0.5
			)
			var grain := sin(TAU * (u * 19.0 + v * 11.0)) * cos(TAU * (v * 17.0 - u * 7.0))
			var pores := sin(TAU * (u * 43.0 + v * 29.0)) * cos(TAU * (v * 37.0 - u * 23.0))
			var shade := clampf(0.53 + broad * 0.13 + grain * 0.09 + pores * 0.045, 0.24, 0.82)
			image.set_pixel(x, y, Color(shade * 1.02, shade, shade * 0.92, 1.0))

	return ImageTexture.create_from_image(image)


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


func get_spawn_cave_center(x: float, z: float) -> Vector3:
	return Vector3(x, SPAWN_CAVE_HEIGHT, z)


func get_spawn_cave_floor_y(x: float, z: float) -> float:
	return get_spawn_cave_center(x, z).y - SPAWN_CAVE_FLOOR_DEPTH


func get_spawn_position(x: float, z: float) -> Vector3:
	return Vector3(x, get_spawn_cave_floor_y(x, z) + 0.18, z)


func _grid_position(gx: int, gy: int, gz: int) -> Vector3:
	return ORIGIN + Vector3(float(gx), float(gy), float(gz)) * STEP


func _density_at(point: Vector3, chunk_key: Vector2i = Vector2i(-1, -1)) -> float:
	# There is no top terrain plane or outdoor surface. This is a solid-rock
	# volume, with the 3D-noise field carving a connected network of caves.
	var tunnel_a: float = cave_tunnel_noise.get_noise_3d(point.x, point.y, point.z)
	var tunnel_b: float = cave_cross_noise.get_noise_3d(point.x, point.y, point.z)
	var chamber_value: float = cave_chamber_noise.get_noise_3d(point.x, point.y, point.z)

	var chamber_strength := clampf((chamber_value + 0.05) / 0.85, 0.0, 1.0)
	var tunnel_width := lerpf(0.13, 0.23, chamber_strength)
	var density: float = (maxf(absf(tunnel_a), absf(tunnel_b)) - tunnel_width) * 10.0

	# Keep the immediate starter area solid before carving the guaranteed room.
	var spawn_distance := Vector2(
		point.x - SPAWN_CAVE_CENTER.x,
		point.z - SPAWN_CAVE_CENTER.y
	).length()
	if spawn_distance <= SPAWN_SAFE_RADIUS:
		density = maxf(density, 2.0)

	# Guaranteed starter chamber with a flat, destructible floor.
	var spawn_center := get_spawn_cave_center(SPAWN_CAVE_CENTER.x, SPAWN_CAVE_CENTER.y)
	var chamber_local := Vector3(
		(point.x - spawn_center.x) / SPAWN_CAVE_HALF_WIDTH,
		(point.y - spawn_center.y) / SPAWN_CAVE_HALF_HEIGHT,
		(point.z - spawn_center.z) / SPAWN_CAVE_HALF_WIDTH
	)
	var ellipsoid_field := (chamber_local.length() - 1.0) * SPAWN_CAVE_HALF_HEIGHT
	var floor_field := get_spawn_cave_floor_y(SPAWN_CAVE_CENTER.x, SPAWN_CAVE_CENTER.y) - point.y
	density = minf(density, maxf(ellipsoid_field, floor_field))

	# Its exit tunnel connects the starter room to the wider cave system.
	var tunnel_start_x := spawn_center.x + SPAWN_CAVE_HALF_WIDTH * 0.72
	var tunnel_end_x := spawn_center.x + SPAWN_TUNNEL_LENGTH
	if point.x >= tunnel_start_x and point.x <= tunnel_end_x:
		var nearest_tunnel_x := clampf(point.x, tunnel_start_x, tunnel_end_x)
		var tunnel_center := Vector3(nearest_tunnel_x, spawn_center.y, spawn_center.z)
		density = minf(density, point.distance_to(tunnel_center) - SPAWN_TUNNEL_RADIUS)

	# Only inspect dig spheres touching this chunk while rebuilding its mesh.
	var dig_list: Array = removed_by_chunk.get(_world_to_chunk(point), [])
	if chunk_key.x >= 0 and chunk_key.y >= 0:
		dig_list = removed_by_chunk.get(chunk_key, [])
	for removed in dig_list:
		var center := Vector3(removed.x, removed.y, removed.z)
		density = minf(density, point.distance_to(center) - removed.w)

	# Apply the boundary AFTER every cave carve and dig sphere. No stored cut
	# can ever turn this perimeter into air.
	var edge_x := minf(point.x - ORIGIN.x, ORIGIN.x + WORLD_WIDTH - point.x)
	var edge_z := minf(point.z - ORIGIN.z, ORIGIN.z + WORLD_DEPTH - point.z)
	var edge_y := minf(point.y - WORLD_BOTTOM, WORLD_TOP - point.y)
	var edge_distance := minf(minf(edge_x, edge_z), edge_y)
	var boundary_field := (WORLD_EDGE_MARGIN - edge_distance) * 2.5 + 0.05
	density = maxf(density, boundary_field)

	return density


func dig(world_position: Vector3, radius: float = 1.45) -> void:
	var safe_radius: float = clampf(radius, 1.25, 3.0)
	var sphere := Vector4(world_position.x, world_position.y, world_position.z, safe_radius)

	var chunk_x := floori((world_position.x - ORIGIN.x) / CHUNK_WORLD_SIZE)
	var chunk_z := floori((world_position.z - ORIGIN.z) / CHUNK_WORLD_SIZE)
	for x in range(maxi(0, chunk_x - 1), mini(CHUNKS_X - 1, chunk_x + 1) + 1):
		for z in range(maxi(0, chunk_z - 1), mini(CHUNKS_Z - 1, chunk_z + 1) + 1):
			var key := Vector2i(x, z)
			var chunk_origin := Vector3(
				ORIGIN.x + float(x) * CHUNK_WORLD_SIZE,
				ORIGIN.y,
				ORIGIN.z + float(z) * CHUNK_WORLD_SIZE
			)
			var nearest := Vector3(
				clampf(world_position.x, chunk_origin.x, chunk_origin.x + CHUNK_WORLD_SIZE),
				clampf(world_position.y, ORIGIN.y, WORLD_TOP),
				clampf(world_position.z, chunk_origin.z, chunk_origin.z + CHUNK_WORLD_SIZE)
			)
			if nearest.distance_to(world_position) > safe_radius + STEP:
				continue

			_store_dig_for_chunk(key, sphere)
			if chunk_nodes.has(key) and not pending_rebuilds.has(key):
				pending_rebuilds.append(key)


func _store_dig_for_chunk(key: Vector2i, sphere: Vector4) -> void:
	var local_spheres: Array = removed_by_chunk.get(key, [])
	var new_center := Vector3(sphere.x, sphere.y, sphere.z)

	# Merge tightly overlapping cuts locally. This keeps density evaluation
	# bounded after long digging sessions without merging distant tunnels.
	for index in range(local_spheres.size()):
		var old: Vector4 = local_spheres[index]
		var old_center := Vector3(old.x, old.y, old.z)
		var distance := old_center.distance_to(new_center)
		if distance < minf(old.w, sphere.w) * 0.65:
			var merged_center := old_center.lerp(new_center, 0.5)
			var merged_radius := clampf(maxf(maxf(old.w, sphere.w), distance * 0.5 + minf(old.w, sphere.w) * 0.8), 1.25, 2.4)
			local_spheres[index] = Vector4(merged_center.x, merged_center.y, merged_center.z, merged_radius)
			removed_by_chunk[key] = local_spheres
			return

	if local_spheres.size() >= MAX_LOCAL_DIG_SPHERES:
		# Fold the oldest two spheres together before adding another one.
		var first: Vector4 = local_spheres.pop_front()
		var second: Vector4 = local_spheres.pop_front()
		var first_center := Vector3(first.x, first.y, first.z)
		var second_center := Vector3(second.x, second.y, second.z)
		var combined_center := first_center.lerp(second_center, 0.5)
		var combined_radius := clampf(first_center.distance_to(second_center) * 0.5 + maxf(first.w, second.w), 1.25, 2.4)
		local_spheres.push_front(Vector4(combined_center.x, combined_center.y, combined_center.z, combined_radius))
	local_spheres.append(sphere)
	removed_by_chunk[key] = local_spheres


func _floor_intersects_dig(world_x: float, world_z: float, floor_y: float, removed: Vector4) -> bool:
	var dx := world_x - removed.x
	var dy := floor_y - removed.y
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
				row.append(_density_at(point, Vector2i(chunk_x, chunk_z)))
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

	_smooth_shared_vertex_normals(vertices, normals)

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
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	chunk.add_child(visual)

	# Every generated triangle is a cave wall, floor or ceiling. There is
	# no surface-height collision; use the complete cave shell instead.
	var cave_faces := PackedVector3Array()
	var starter_center := get_spawn_cave_center(SPAWN_CAVE_CENTER.x, SPAWN_CAVE_CENTER.y)
	var starter_floor_y := get_spawn_cave_floor_y(SPAWN_CAVE_CENTER.x, SPAWN_CAVE_CENTER.y)
	var starter_floor_radius := SPAWN_CAVE_HALF_WIDTH * sqrt(
		1.0 - pow(SPAWN_CAVE_FLOOR_DEPTH / SPAWN_CAVE_HALF_HEIGHT, 2.0)
	) - 0.15

	for vertex_index in range(0, vertices.size(), 3):
		var face_center := (
			vertices[vertex_index]
			+ vertices[vertex_index + 1]
			+ vertices[vertex_index + 2]
		) / 3.0 + chunk_origin
		var on_starter_floor := (
			Vector2(face_center.x - starter_center.x, face_center.z - starter_center.z).length() < starter_floor_radius
			and absf(face_center.y - starter_floor_y) < 0.65
		)
		if on_starter_floor:
			continue

		# Reverse the visual winding for the collision shell so its faces
		# point from solid rock into the walkable cave air.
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

	# Only the starter chamber has a dedicated flat floor patch. Everywhere
	# else uses the same editable 3D cave shell for floors, walls and ceiling.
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
				var local_key := _world_to_chunk(center)
				var local_spheres: Array = removed_by_chunk.get(local_key, [])
				for removed in local_spheres:
					if _floor_intersects_dig(world_x, world_z, floor_y, removed):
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


func _smooth_shared_vertex_normals(vertices: PackedVector3Array, normals: PackedVector3Array) -> void:
	var normal_sums: Dictionary = {}
	for index in range(vertices.size()):
		var point: Vector3 = vertices[index]
		var key := Vector3i(roundi(point.x * 1000.0), roundi(point.y * 1000.0), roundi(point.z * 1000.0))
		var accumulated: Vector3 = normal_sums.get(key, Vector3.ZERO)
		normal_sums[key] = accumulated + normals[index]

	for index in range(vertices.size()):
		var point: Vector3 = vertices[index]
		var key := Vector3i(roundi(point.x * 1000.0), roundi(point.y * 1000.0), roundi(point.z * 1000.0))
		var average: Vector3 = normal_sums.get(key, normals[index])
		normals[index] = average.normalized()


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
	colors.append(Color.WHITE)
	colors.append(Color.WHITE)
	colors.append(Color.WHITE)
