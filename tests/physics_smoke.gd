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
		push_error("WORMING_SMOKE: player did not settle on solid terrain")
		quit(1)
		return

	var start_position: Vector3 = player.global_position
	Input.action_press("move_forward")
	for _frame in range(45):
		await physics_frame
	Input.action_release("move_forward")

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
