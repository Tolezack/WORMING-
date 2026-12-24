extends SceneTree
## Headless regression test for the shift-lock camera, digging and player movement.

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

	var camera_pivot := player.get_node_or_null("CameraPivot") as Node3D
	if camera_pivot == null:
		push_error("WORMING_SMOKE: shift-lock camera pivot is missing")
		quit(1)
		return
	var spring_arm := camera_pivot.get_node_or_null("CameraSpringArm") as SpringArm3D
	if spring_arm == null:
		push_error("WORMING_SMOKE: camera spring arm is missing")
		quit(1)
		return
	var camera := spring_arm.get_node_or_null("WormCamera") as Camera3D
	if camera == null or not camera.current or spring_arm.spring_length < 4.0:
		push_error("WORMING_SMOKE: third-person camera is not positioned behind the worm")
		quit(1)
		return
	if spring_arm.collision_mask != 1 or spring_arm.margin < 0.2 or camera.near < 0.1:
		push_error("WORMING_SMOKE: camera collision protection is not configured")
		quit(1)
		return
	if InputMap.has_action("toggle_view"):
		push_error("WORMING_SMOKE: obsolete camera toggle action still exists")
		quit(1)
		return

	var headlamp := camera.get_node_or_null("CavernHeadlamp") as SpotLight3D
	var body_fill := player.get_node_or_null("WormBodyFillLight") as OmniLight3D
	if headlamp == null or headlamp.shadow_enabled or body_fill == null or body_fill.shadow_enabled:
		push_error("WORMING_SMOKE: cave lighting is missing or uses expensive shadows")
		quit(1)
		return

	var rig_mesh := player.find_child("ContinuousWormBody", true, false) as MeshInstance3D
	if rig_mesh == null or not _mesh_has_godot_front_winding(rig_mesh.mesh as ArrayMesh):
		push_error("WORMING_SMOKE: worm body triangle winding is reversed")
		quit(1)
		return
	if (camera.cull_mask & 7) != 7 or (rig_mesh.layers & 2) == 0:
		push_error("WORMING_SMOKE: player body or face is hidden from the shoulder camera")
		quit(1)
		return
	var weapon_anchor := player.get_node_or_null("BodyWeaponMount") as Node3D
	if weapon_anchor == null or weapon_anchor.get_child_count() == 0:
		push_error("WORMING_SMOKE: body-mounted weapon is missing")
		quit(1)
		return
	var weapon_model := weapon_anchor.get_child(0) as Node3D
	if weapon_model == null or weapon_model.scale.x > 0.5:
		push_error("WORMING_SMOKE: weapon model is still oversized")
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

	if terrain.has_method("get_surface_height"):
		push_error("WORMING_SMOKE: outdoor surface heightfield is still present")
		quit(1)
		return
	if spawn_chunk.find_child("SurfaceWalkCollision", true, false) != null:
		push_error("WORMING_SMOKE: outdoor surface collision is still present")
		quit(1)
		return
	if spawn_chunk.find_child("StarterCavernFloorCollision", true, false) == null:
		push_error("WORMING_SMOKE: starter cave floor collision is missing")
		quit(1)
		return

	var hard_bounds := terrain.get_node_or_null("IndestructibleWorldBounds") as StaticBody3D
	if hard_bounds == null:
		push_error("WORMING_SMOKE: indestructible world boundary collider is missing")
		quit(1)
		return
	var hard_bound_shapes := 0
	for child in hard_bounds.get_children():
		if child is CollisionShape3D:
			hard_bound_shapes += 1
	if hard_bound_shapes != 6:
		push_error("WORMING_SMOKE: all six indestructible world boundaries were not created")
		quit(1)
		return
	var boundary_probe := Vector3(-74.0, -10.0, 6.0)
	if float(terrain.call("_density_at", boundary_probe)) <= 0.0:
		push_error("WORMING_SMOKE: world boundary is not solid before digging")
		quit(1)
		return
	terrain.call("dig", boundary_probe, 3.0)
	if float(terrain.call("_density_at", boundary_probe)) <= 0.0:
		push_error("WORMING_SMOKE: digging can remove the protected world boundary")
		quit(1)
		return
	if float(terrain.call("_density_at", Vector3(-81.0, -10.0, 6.0))) <= 0.0:
		push_error("WORMING_SMOKE: volume outside world bounds is not solid")
		quit(1)
		return

	var cave_center: Vector3 = terrain.call("get_spawn_cave_center", 6.0, 6.0)
	if cave_center.distance_to(player.global_position) > 3.0:
		push_error("WORMING_SMOKE: player is not standing on the starter cave floor")
		quit(1)
		return
	for height in [0.12, 0.38, 0.70, 0.98]:
		var body_sample := player.global_position + Vector3(0.0, height, 0.0)
		if float(terrain.call("_density_at", body_sample)) >= 0.0:
			push_error("WORMING_SMOKE: starter cave does not contain the player capsule")
			quit(1)
			return
	var roof_sample := cave_center + Vector3.UP * 4.1
	if float(terrain.call("_density_at", roof_sample)) <= 0.0:
		push_error("WORMING_SMOKE: starter cave ceiling is missing")
		quit(1)
		return

	var terrain_material: StandardMaterial3D = terrain.get("terrain_material")
	if terrain_material == null or terrain_material.albedo_texture == null or not terrain_material.uv1_triplanar or not terrain_material.uv1_world_triplanar:
		push_error("WORMING_SMOKE: world-space rock texture is missing")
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

	var wall_point := Vector3(14.0, -10.0, 14.0)
	if float(terrain.call("_density_at", wall_point)) <= 0.1:
		push_error("WORMING_SMOKE: local cave wall is not solid before digging")
		quit(1)
		return
	terrain.call("dig", wall_point, 2.0)
	if float(terrain.call("_density_at", wall_point)) >= 0.0:
		push_error("WORMING_SMOKE: digging did not remove solid cave rock")
		quit(1)
		return
	var local_key: Vector2i = terrain.call("_world_to_chunk", wall_point)
	var local_carves: Dictionary = terrain.get("removed_by_chunk")
	if not local_carves.has(local_key):
		push_error("WORMING_SMOKE: dig sphere was not stored in the affected chunk")
		quit(1)
		return

	var cuts_before_weapon_hit: int = (local_carves[local_key] as Array).size()
	var weapon_hit_position := Vector3(18.0, -10.0, 18.0)
	var weapon_hit_handled: bool = player.call(
		"_apply_weapon_terrain_impact",
		spawn_chunk,
		weapon_hit_position,
		Vector3.UP,
		1.4
	)
	var cuts_after_weapon_hit: int = (terrain.get("removed_by_chunk").get(local_key, []) as Array).size()
	if not weapon_hit_handled or cuts_after_weapon_hit <= cuts_before_weapon_hit:
		push_error("WORMING_SMOKE: weapon impact did not excavate terrain")
		quit(1)
		return

	# One weapon impact can touch more than four chunks. Let the real rebuild
	# queue drain instead of assuming a fixed number of affected neighbors.
	for _frame in range(32):
		if terrain.get("pending_rebuilds").is_empty():
			break
		await process_frame
	if not terrain.get("pending_rebuilds").is_empty():
		push_error("WORMING_SMOKE: queued chunk rebuilds did not drain within the frame budget")
		quit(1)
		return

	# Deliberately put the character inside nearby solid rock. Recovery must
	# find the last safe location or return the player to the starter cavern.
	var embedded_position := Vector3(18.0, -10.0, 14.0)
	if float(terrain.call("_density_at", embedded_position + Vector3(0.0, 0.55, 0.0))) <= 0.0:
		push_error("WORMING_SMOKE: overlap recovery test position is not solid")
		quit(1)
		return
	player.global_position = embedded_position
	player.call("recover_from_terrain_edit")
	for _frame in range(5):
		await physics_frame
	if not player.call("is_capsule_position_clear", player.global_position):
		push_error("WORMING_SMOKE: player remained trapped inside terrain after recovery")
		quit(1)
		return

	print("WORMING_SMOKE_OK: closed cave volume; shift-lock shoulder camera; visible worm body; compact weapons; protected unbreakable boundaries; weapon terrain carving; moved %.2f units; trapped-player recovery" % moved_distance)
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
