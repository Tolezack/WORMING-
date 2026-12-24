extends SceneTree
## Headless regression test for spawn collision and player movement.

func _initialize() -> void:
	call_deferred("_run_test")


func _run_test() -> void:
	var packed := load("res://scenes/main.tscn") as PackedScene
	if packed == null:
		push_error("WORMING_SMOKE: could not load main scene")
		quit(1)
		return

	var game := packed.instantiate()
	root.add_child(game)
	await process_frame

	var player := game.get_node_or_null("PlayerWorm") as CharacterBody3D
	if player == null:
		push_error("WORMING_SMOKE: PlayerWorm was not created")
		quit(1)
		return

	var terrain = game.get_node_or_null("Large_3D_Noise_Cavern_World")
	if terrain == null:
		push_error("WORMING_SMOKE: terrain generator was not created")
		quit(1)
		return

	var camera := player.get_node_or_null("WormCamera") as Camera3D
	if camera == null or not camera.current or camera.position != Vector3(0.0, 0.66, -0.43):
		push_error("WORMING_SMOKE: player camera is not locked to first person")
		quit(1)
		return
	if InputMap.has_action("toggle_view"):
		push_error("WORMING_SMOKE: third-person toggle still exists")
		quit(1)
		return

	var rig_mesh := player.find_child("ContinuousWormBody", true, false) as MeshInstance3D
	if rig_mesh == null or not _mesh_has_godot_front_winding(rig_mesh.mesh as ArrayMesh):
		push_error("WORMING_SMOKE: worm body triangle winding is reversed")
		quit(1)
		return

	var chunk_nodes: Dictionary = terrain.get("chunk_nodes")
	if chunk_nodes.is_empty():
		push_error("WORMING_SMOKE: spawn terrain chunk is missing")
		quit(1)
		return
	var spawn_chunk: Node3D = chunk_nodes.values()[0]
	var terrain_mesh := spawn_chunk.get_node_or_null("TerrainMesh") as MeshInstance3D
	if terrain_mesh == null or not _mesh_has_godot_front_winding(terrain_mesh.mesh as ArrayMesh):
		push_error("WORMING_SMOKE: terrain triangle winding is reversed")
		quit(1)
		return

	var surface_y: float = terrain.call("get_surface_height", player.global_position.x, player.global_position.z)
	for depth in [8.0, 15.0, 23.0]:
		var sample := Vector3(player.global_position.x, surface_y - depth, player.global_position.z)
		if float(terrain.call("_density_at", sample)) <= 0.0:
			push_error("WORMING_SMOKE: spawn safety column contains a cave")
			quit(1)
			return

	for _frame in range(40):
		await physics_frame

	if not player.is_on_floor():
		var terrain_node = game.get_node_or_null("Large_3D_Noise_Cavern_World")
		var chunk_count: int = 0
		if terrain_node != null:
			chunk_count = terrain_node.get("chunk_nodes").size()
		var ray_start := player.global_position + Vector3(0.0, 8.0, 0.0)
		var ray_end := player.global_position - Vector3(0.0, 12.0, 0.0)
		var ray_query := PhysicsRayQueryParameters3D.create(ray_start, ray_end)
		ray_query.exclude = [player.get_rid()]
		var floor_hit := player.get_world_3d().direct_space_state.intersect_ray(ray_query)
		print("WORMING_DEBUG position=", player.global_position, " velocity=", player.velocity, " chunks=", chunk_count, " ray_hit=", floor_hit)
		push_error("WORMING_SMOKE: player did not settle on solid terrain")
		quit(1)
		return

	var start_position: Vector3 = player.global_position
	print("WORMING_DEBUG before_move=", start_position, " strength_before=", Input.get_action_strength("move_forward"))
	Input.action_press("move_forward", 1.0)
	print("WORMING_DEBUG strength_after_press=", Input.get_action_strength("move_forward"), " vector=", Input.get_vector("move_left", "move_right", "move_forward", "move_back"))
	for frame_index in range(45):
		await physics_frame
		if frame_index == 0 or frame_index == 20 or frame_index == 44:
			print("WORMING_DEBUG frame=", frame_index, " pos=", player.global_position, " velocity=", player.velocity, " strength=", Input.get_action_strength("move_forward"))
	Input.action_release("move_forward")
	print("WORMING_DEBUG after_move=", player.global_position)

	var moved_distance := Vector2(
		player.global_position.x - start_position.x,
		player.global_position.z - start_position.z
	).length()

	if moved_distance < 1.0:
		push_error("WORMING_SMOKE: movement input did not move the player")
		quit(1)
		return

	var current_surface_y: float = terrain.call("get_surface_height", player.global_position.x, player.global_position.z)
	var underground_point := Vector3(player.global_position.x, current_surface_y - 10.0, player.global_position.z)
	terrain.call("dig", underground_point, 2.0)
	if float(terrain.call("_density_at", underground_point)) >= 0.0:
		push_error("WORMING_SMOKE: underground dig did not remove solid terrain")
		quit(1)
		return
	var spawn_surface_point := Vector3(player.global_position.x, current_surface_y, player.global_position.z)
	if float(terrain.call("_density_at", spawn_surface_point)) < -0.001:
		push_error("WORMING_SMOKE: underground dig incorrectly removed the surface")
		quit(1)
		return
	var removed_spheres: Array[Vector4] = terrain.get("removed_spheres")
	if terrain.call("_surface_intersects_dig", player.global_position.x, player.global_position.z, current_surface_y, removed_spheres.back()):
		push_error("WORMING_SMOKE: underground dig opened a surface hole")
		quit(1)
		return

	print("WORMING_SMOKE_OK: grounded; moved %.2f units; correct mesh winding; first-person only; underground dig kept surface solid" % moved_distance)
	quit(0)


func _mesh_has_godot_front_winding(mesh: ArrayMesh) -> bool:
	if mesh == null or mesh.get_surface_count() == 0:
		return false
	var arrays := mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices := PackedInt32Array()
	if arrays[Mesh.ARRAY_INDEX] != null:
		indices = arrays[Mesh.ARRAY_INDEX]
	var checked := 0

	if indices.is_empty():
		for i in range(0, vertices.size(), 3):
			if i + 2 >= vertices.size():
				return false
			var geometric_normal := (vertices[i + 1] - vertices[i]).cross(vertices[i + 2] - vertices[i])
			if geometric_normal.length_squared() < 0.000001:
				continue
			var visible_normal := (normals[i] + normals[i + 1] + normals[i + 2]).normalized()
			if geometric_normal.normalized().dot(visible_normal) >= -0.0001:
				return false
			checked += 1
	else:
		for i in range(0, indices.size(), 3):
			if i + 2 >= indices.size():
				return false
			var a: int = indices[i]
			var b: int = indices[i + 1]
			var c: int = indices[i + 2]
			var geometric_normal := (vertices[b] - vertices[a]).cross(vertices[c] - vertices[a])
			if geometric_normal.length_squared() < 0.000001:
				continue
			if geometric_normal.normalized().dot(normals[a].normalized()) >= -0.0001:
				return false
			checked += 1

	return checked > 0
