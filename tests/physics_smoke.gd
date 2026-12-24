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

	print("WORMING_SMOKE_OK: spawn grounded; moved %.2f units" % moved_distance)
	quit(0)
