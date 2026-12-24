extends CharacterBody3D
## Worm player: first-person by default, third-person camera follows the whole rig.
## The weapon is mounted to the worm body, never to the camera.

signal health_changed(current: int, maximum: int)
signal ammo_changed(current: int, reserve: int, weapon_name: String)
signal died

const WORM_RIG = preload("res://scripts/worm_rig.gd")
const SCATTERGUN_MODEL = preload("res://scripts/scattergun_model.gd")

const SPEED := 7.0
const JUMP_VELOCITY := 6.6
const GRAVITY := 19.0
const MOUSE_SENSITIVITY := 0.0022
const DIG_INTERVAL := 0.24
const DIG_RADIUS := 2.35
const WEAPONS := [
	{"name": "SCATTERGUN", "damage": 22, "rate": 0.19, "mag": 24, "reserve": 120, "reload": 1.35, "spread": 0.009},
	{"name": "GRENADE LAUNCHER", "damage": 48, "rate": 0.72, "mag": 6, "reserve": 42, "reload": 1.65, "spread": 0.018},
	{"name": "MINIGUN", "damage": 12, "rate": 0.075, "mag": 40, "reserve": 200, "reload": 1.8, "spread": 0.035}
]

var health := 100
var maximum_health := 100
var current_weapon := 0
var ammo := [24, 6, 40]
var reserve_ammo := [120, 42, 200]
var fire_timer := 0.0
var dig_timer := 0.0
var reloading := false
var is_dead := false
var third_person_view := false
var spawn_position := Vector3(0.0, 6.0, 0.0)

var camera: Camera3D
var weapon_anchor: Node3D
var weapon_node: Node3D
var rig: Node3D


func _ready() -> void:
	name = "PlayerWorm"
	collision_layer = 1
	collision_mask = 1
	floor_snap_length = 0.45
	floor_stop_on_slope = true
	safe_margin = 0.025

	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.38
	capsule.height = 1.08
	var collision := CollisionShape3D.new()
	collision.shape = capsule
	collision.position.y = 0.54
	add_child(collision)

	rig = WORM_RIG.new()
	rig.set("body_color", Color(0.31, 0.76, 0.24))
	rig.set("visual_layer", 2)
	rig.position = Vector3(0.0, 0.46, 0.0)
	add_child(rig)
	rig.call("set_visual_layer", 2)

	camera = Camera3D.new()
	camera.name = "WormCamera"
	camera.position = Vector3(0.0, 0.66, -0.43)
	camera.current = true
	camera.cull_mask = 1
	camera.fov = 84.0
	add_child(camera)

	# The mount is a child of the player root. It follows body yaw and gets
	# the camera pitch, but it never inherits the camera's position.
	weapon_anchor = Node3D.new()
	weapon_anchor.name = "BodyWeaponMount"
	weapon_anchor.position = Vector3(0.38, 0.58, -0.34)
	weapon_anchor.rotation.x = camera.rotation.x
	add_child(weapon_anchor)
	_equip_weapon(0)

	health_changed.emit(health, maximum_health)
	_emit_ammo()


func _process(_delta: float) -> void:
	if is_instance_valid(weapon_anchor) and is_instance_valid(camera):
		weapon_anchor.rotation.x = camera.rotation.x


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
		return

	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * MOUSE_SENSITIVITY)
		camera.rotate_x(-event.relative.y * MOUSE_SENSITIVITY)
		camera.rotation.x = clampf(camera.rotation.x, deg_to_rad(-78.0), deg_to_rad(78.0))

	if event.is_action_pressed("weapon_1"):
		switch_weapon(0)
	elif event.is_action_pressed("weapon_2"):
		switch_weapon(1)
	elif event.is_action_pressed("weapon_3"):
		switch_weapon(2)
	elif event.is_action_pressed("reload"):
		reload_weapon()
	elif event.is_action_pressed("toggle_view"):
		_toggle_view()


func _toggle_view() -> void:
	third_person_view = not third_person_view
	if third_person_view:
		camera.position = Vector3(0.0, 1.65, 6.0)
		camera.rotation.x = clampf(camera.rotation.x - deg_to_rad(14.0), deg_to_rad(-78.0), deg_to_rad(78.0))
		camera.cull_mask = 3
	else:
		camera.position = Vector3(0.0, 0.66, -0.43)
		camera.rotation.x = clampf(camera.rotation.x + deg_to_rad(14.0), deg_to_rad(-78.0), deg_to_rad(78.0))
		camera.cull_mask = 1


func _physics_process(delta: float) -> void:
	if is_dead:
		return

	fire_timer = maxf(0.0, fire_timer - delta)
	dig_timer = maxf(0.0, dig_timer - delta)

	var input_vector := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var move_direction := (transform.basis * Vector3(input_vector.x, 0.0, input_vector.y)).normalized()
	velocity.x = move_toward(velocity.x, move_direction.x * SPEED, 22.0 * delta)
	velocity.z = move_toward(velocity.z, move_direction.z * SPEED, 22.0 * delta)

	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	else:
		velocity.y = -0.25
		if Input.is_action_just_pressed("jump"):
			velocity.y = JUMP_VELOCITY

	move_and_slide()
	rig.call("set_motion", Vector2(velocity.x, velocity.z).length() / SPEED)

	if Input.is_action_pressed("fire") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_try_fire()
	if Input.is_action_pressed("dig") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_try_dig()


func _try_fire() -> void:
	if fire_timer > 0.0 or reloading:
		return
	var weapon: Dictionary = WEAPONS[current_weapon]
	if int(ammo[current_weapon]) <= 0:
		reload_weapon()
		return

	fire_timer = float(weapon["rate"])
	ammo[current_weapon] = int(ammo[current_weapon]) - 1
	var origin := camera.global_position
	var direction := -camera.global_transform.basis.z
	var spread := float(weapon["spread"])
	direction += camera.global_transform.basis.x * randf_range(-spread, spread)
	direction += camera.global_transform.basis.y * randf_range(-spread, spread)
	var endpoint := origin + direction.normalized() * 100.0

	var query := PhysicsRayQueryParameters3D.create(origin, endpoint)
	query.exclude = [get_rid()]
	query.collision_mask = 1
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		endpoint = hit.position
		var collider: Object = hit.get("collider")
		if collider != null and collider.has_method("take_damage"):
			collider.call("take_damage", int(weapon["damage"]))

	_spawn_tracer(origin, endpoint)
	_emit_ammo()


func _try_dig() -> void:
	if dig_timer > 0.0:
		return
	dig_timer = DIG_INTERVAL

	var origin := camera.global_position
	var endpoint := origin + (-camera.global_transform.basis.z) * 85.0
	var query := PhysicsRayQueryParameters3D.create(origin, endpoint)
	query.exclude = [get_rid()]
	query.collision_mask = 1
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return

	var collider: Object = hit.get("collider")
	if collider != null and collider.has_method("dig"):
		collider.call("dig", hit.position, DIG_RADIUS)


func _spawn_tracer(from: Vector3, to: Vector3) -> void:
	var immediate := ImmediateMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(1.0, 0.72, 0.28, 0.9)
	immediate.surface_begin(Mesh.PRIMITIVE_LINES, material)
	immediate.surface_add_vertex(from)
	immediate.surface_add_vertex(to)
	immediate.surface_end()

	var tracer := MeshInstance3D.new()
	tracer.mesh = immediate
	tracer.global_transform = Transform3D.IDENTITY
	get_tree().current_scene.add_child(tracer)
	get_tree().create_timer(0.055).timeout.connect(tracer.queue_free)


func reload_weapon() -> void:
	if reloading:
		return
	var weapon: Dictionary = WEAPONS[current_weapon]
	var magazine_size: int = int(weapon["mag"])
	var missing: int = magazine_size - int(ammo[current_weapon])
	if missing <= 0 or int(reserve_ammo[current_weapon]) <= 0:
		return
	reloading = true
	get_tree().create_timer(float(weapon["reload"])).timeout.connect(_finish_reload)


func _finish_reload() -> void:
	var magazine_size: int = int(WEAPONS[current_weapon]["mag"])
	var amount: int = mini(magazine_size - int(ammo[current_weapon]), int(reserve_ammo[current_weapon]))
	ammo[current_weapon] = int(ammo[current_weapon]) + amount
	reserve_ammo[current_weapon] = int(reserve_ammo[current_weapon]) - amount
	reloading = false
	_emit_ammo()


func switch_weapon(index: int) -> void:
	if index < 0 or index >= WEAPONS.size() or index == current_weapon:
		return
	current_weapon = index
	reloading = false
	_equip_weapon(index)
	_emit_ammo()


func _equip_weapon(index: int) -> void:
	if weapon_node != null:
		weapon_node.queue_free()
		weapon_node = null
	weapon_node = SCATTERGUN_MODEL.new()
	weapon_node.call("set_variant", index)
	weapon_anchor.add_child(weapon_node)


func _emit_ammo() -> void:
	var weapon: Dictionary = WEAPONS[current_weapon]
	ammo_changed.emit(int(ammo[current_weapon]), int(reserve_ammo[current_weapon]), String(weapon["name"]))


func take_damage(amount: int) -> void:
	if is_dead:
		return
	health = maxi(0, health - amount)
	health_changed.emit(health, maximum_health)
	if health <= 0:
		_die()


func _die() -> void:
	is_dead = true
	died.emit()
	velocity = Vector3.ZERO
	get_tree().create_timer(1.4).timeout.connect(_respawn)


func _respawn() -> void:
	global_position = spawn_position
	health = maximum_health
	is_dead = false
	health_changed.emit(health, maximum_health)
