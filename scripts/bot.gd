extends CharacterBody3D
## Lightweight arena bot: follows the player and fires short-range bursts.

signal died

const WORM_RIG = preload("res://scripts/worm_rig.gd")
const SPEED := 4.2
const GRAVITY := 22.0
const ATTACK_RANGE := 28.0

var target: Node3D
var health := 100
var attack_timer := 1.0
var rig: Node3D


func _ready() -> void:
	name = "WormBot"
	collision_layer = 1
	collision_mask = 1
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.43
	capsule.height = 1.65
	var collision := CollisionShape3D.new()
	collision.shape = capsule
	collision.position.y = 0.83
	add_child(collision)

	rig = WORM_RIG.new()
	rig.set("body_color", Color(0.84, 0.34, 0.18))
	rig.set("visual_layer", 1)
	rig.position = Vector3(0.0, 0.05, 0.0)
	add_child(rig)


func set_target(player: Node3D) -> void:
	target = player


func _physics_process(delta: float) -> void:
	if not is_instance_valid(target):
		return

	attack_timer -= delta
	var offset: Vector3 = target.global_position - global_position
	var flat_offset := Vector3(offset.x, 0.0, offset.z)
	var distance := flat_offset.length()
	if distance > 2.6:
		var direction := flat_offset.normalized()
		velocity.x = move_toward(velocity.x, direction.x * SPEED, 13.0 * delta)
		velocity.z = move_toward(velocity.z, direction.z * SPEED, 13.0 * delta)
		look_at(Vector3(target.global_position.x, global_position.y, target.global_position.z), Vector3.UP)
	else:
		velocity.x = move_toward(velocity.x, 0.0, 16.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 16.0 * delta)

	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	else:
		velocity.y = -0.5

	move_and_slide()
	rig.call("set_motion", Vector2(velocity.x, velocity.z).length() / SPEED)

	if distance <= ATTACK_RANGE and attack_timer <= 0.0:
		_attack_player()


func _attack_player() -> void:
	attack_timer = randf_range(1.25, 2.0)
	var origin := global_position + Vector3(0.0, 1.15, 0.0)
	var aim_point := target.global_position + Vector3(0.0, 1.05, 0.0)
	var query := PhysicsRayQueryParameters3D.create(origin, aim_point)
	query.exclude = [get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty() and hit.get("collider") == target:
		target.call("take_damage", 7)


func take_damage(amount: int) -> void:
	health -= amount
	if health <= 0:
		died.emit()
		queue_free()
