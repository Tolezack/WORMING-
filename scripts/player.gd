extends CharacterBody3D
## Worm player controlled with a shift-lock shoulder camera.
## The weapon is mounted near the head and remains part of the worm body.

signal health_changed(current: int, maximum: int)
signal ammo_changed(current: int, reserve: int, weapon_name: String)
signal died

const WORM_RIG = preload("res://scripts/worm_rig.gd")
const SCATTERGUN_MODEL = preload("res://scripts/scattergun_model.gd")

const SPEED := 7.0
const JUMP_VELOCITY := 6.6
const GRAVITY := 19.0
const MOUSE_SENSITIVITY := 0.0022
const DIG_INTERVAL := 0.28
const DIG_RADIUS := 1.45
const DIG_RANGE := 9.0
const WEAPON_RANGE := 65.0
const WEAPONS := [
	{"name": "SCATTERGUN", "damage": 22, "rate": 0.19, "mag": 24, "reserve": 120, "reload": 1.35, "spread": 0.009, "terrain_radius": 1.4},
	{"name": "GRENADE LAUNCHER", "damage": 48, "rate": 0.72, "mag": 6, "reserve": 42, "reload": 1.65, "spread": 0.018, "terrain_radius": 2.25},
	{"name": "MINIGUN", "damage": 12, "rate": 0.075, "mag": 40, "reserve": 200, "reload": 1.8, "spread": 0.035, "terrain_radius": 1.25}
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
var spawn_position := Vector3(0.0, 6.0, 0.0)

var camera: Camera3D
var camera_pivot: Node3D
var spring_arm: SpringArm3D
var weapon_anchor: Node3D
var weapon_node: Node3D
var rig: Node3D
var body_collision: CollisionShape3D
var terrain_generator: Node3D
var last_safe_position := Vector3.ZERO


func set_terrain_generator(generator: Node3D) -> void:
	terrain_generator = generator


func _ready() -> void:
	name = "PlayerWorm"
	add_to_group("terrain_players")
	last_safe_position = spawn_position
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
	body_collision = collision
	add_child(collision)

	rig = WORM_RIG.new()
	rig.set("body_color", Color(0.31, 0.76, 0.24))
	rig.set("visual_layer", 2)
	rig.position = Vector3(0.0, 0.46, 0.0)
	add_child(rig)
	rig.call("set_visual_layer", 2)

	# Shift-lock style shoulder camera. The camera stays behind and to the
	# right of the worm, while mouse X rotates the body and mouse Y pitches
	# this pivot. SpringArm3D uses the camera frustum to stop at cave walls.
	camera_pivot = Node3D.new()
	camera_pivot.name = "CameraPivot"
	camera_pivot.position = Vector3(0.0, 0.86, 0.0)
	camera_pivot.rotation.x = deg_to_rad(-8.0)
	add_child(camera_pivot)

	spring_arm = SpringArm3D.new()
	spring_arm.name = "CameraSpringArm"
	spring_arm.position = Vector3(0.58, 0.10, 0.0)
	spring_arm.spring_length = 4.6
	spring_arm.margin = 0.28
	spring_arm.collision_mask = 1
	camera_pivot.add_child(spring_arm)

	camera = Camera3D.new()
	camera.name = "WormCamera"
	camera.current = true
	# Layer 1 is the world, layer 2 is the worm body and layer 3 is its face.
	camera.cull_mask = 7
	camera.fov = 78.0
	camera.near = 0.12
	spring_arm.add_child(camera)
	spring_arm.add_excluded_object(get_rid())

	var headlamp := SpotLight3D.new()
	headlamp.name = "CavernHeadlamp"
	headlamp.position = Vector3(0.0, 0.04, 0.02)
	headlamp.light_color = Color(1.0, 0.84, 0.68)
	headlamp.light_energy = 2.1
	headlamp.spot_range = 25.0
	headlamp.spot_angle = 58.0
	headlamp.shadow_enabled = false
	headlamp.light_specular = 0.35
	camera.add_child(headlamp)

	var body_fill := OmniLight3D.new()
	body_fill.name = "WormBodyFillLight"
	body_fill.position = Vector3(0.0, 0.72, 0.28)
	body_fill.light_color = Color(0.76, 0.86, 1.0)
	body_fill.light_energy = 0.65
	body_fill.omni_range = 13.0
	body_fill.shadow_enabled = false
	add_child(body_fill)

	# The weapon stays attached near the head, follows camera pitch and is
	# deliberately smaller than the old oversized first-person model.
	weapon_anchor = Node3D.new()
	weapon_anchor.name = "BodyWeaponMount"
	weapon_anchor.position = Vector3(0.34, 0.54, -0.34)
	weapon_anchor.rotation.x = camera_pivot.rotation.x
	add_child(weapon_anchor)
	_equip_weapon(0)

	health_changed.emit(health, maximum_health)
	_emit_ammo()


func _process(_delta: float) -> void:
	if is_instance_valid(weapon_anchor) and is_instance_valid(camera_pivot):
		weapon_anchor.rotation.x = camera_pivot.rotation.x


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
		return

	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		# Shift-lock: horizontal mouse motion turns the worm; vertical motion
		# tilts the shoulder camera without rolling the character.
		rotate_y(-event.relative.x * MOUSE_SENSITIVITY)
		camera_pivot.rotate_x(-event.relative.y * MOUSE_SENSITIVITY)
		camera_pivot.rotation.x = clampf(camera_pivot.rotation.x, deg_to_rad(-65.0), deg_to_rad(35.0))

	if event.is_action_pressed("weapon_1"):
		switch_weapon(0)
	elif event.is_action_pressed("weapon_2"):
		switch_weapon(1)
	elif event.is_action_pressed("weapon_3"):
		switch_weapon(2)
	elif event.is_action_pressed("reload"):
		reload_weapon()
	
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
	if is_on_floor():
		last_safe_position = global_position
	rig.call("set_motion", Vector2(velocity.x, velocity.z).length() / SPEED)

	if Input.is_action_pressed("fire") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_try_fire()
	if Input.is_action_pressed("dig") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_try_dig()


func recover_from_terrain_edit() -> void:
	if not is_inside_tree() or is_dead:
		return
	call_deferred("_recover_from_terrain_overlap")


func _recover_from_terrain_overlap() -> void:
	# Wait until the deferred chunk rebuild has reached the physics server.
	await get_tree().physics_frame
	if not is_inside_tree() or is_dead or body_collision == null:
		return
	if is_capsule_position_clear(global_position):
		return

	var original_position := global_position

	# First try to escape a newly formed ceiling or floor by moving upward.
	for step in range(1, 15):
		var candidate := original_position + Vector3.UP * (float(step) * 0.25)
		if is_capsule_position_clear(candidate):
			_apply_recovery_position(candidate)
			return

	# If the player is enclosed by a broken wall, search nearby free space.
	var directions := [
		Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN,
		Vector2(1.0, 1.0).normalized(), Vector2(1.0, -1.0).normalized(),
		Vector2(-1.0, 1.0).normalized(), Vector2(-1.0, -1.0).normalized()
	]
	for lift in [0.25, 0.75, 1.25, 1.75]:
		for radius in [0.6, 1.2, 1.8, 2.4, 3.0]:
			for direction in directions:
				var candidate := original_position + Vector3(
					direction.x * radius,
					lift,
					direction.y * radius
				)
				if is_capsule_position_clear(candidate):
					_apply_recovery_position(candidate)
					return

	# Prefer the last grounded point; if that was destroyed too, return to
	# the protected starter cavern instead of leaving the player trapped.
	if is_capsule_position_clear(last_safe_position):
		_apply_recovery_position(last_safe_position)
		return

	for lift in [0.18, 0.45, 0.75, 1.05, 1.35, 1.65]:
		var spawn_candidate: Vector3 = spawn_position + Vector3.UP * float(lift)
		if is_capsule_position_clear(spawn_candidate):
			_apply_recovery_position(spawn_candidate)
			return

	_apply_recovery_position(spawn_position + Vector3.UP * 1.0)


func _apply_recovery_position(candidate: Vector3) -> void:
	global_position = candidate
	velocity = Vector3.ZERO
	reset_physics_interpolation()


func is_capsule_position_clear(candidate: Vector3) -> bool:
	if body_collision == null or body_collision.shape == null:
		return false

	# Sample the whole capsule against the voxel density field. This catches
	# a character embedded deeply inside a solid section, which may not
	# intersect the surface triangles of a concave collider.
	if is_instance_valid(terrain_generator):
		var sample_heights := [0.12, 0.38, 0.70, 0.98]
		var sample_directions := [
			Vector2.ZERO, Vector2.RIGHT, Vector2.LEFT, Vector2.UP,
			Vector2.DOWN, Vector2(1.0, 1.0).normalized(),
			Vector2(1.0, -1.0).normalized(),
			Vector2(-1.0, 1.0).normalized(),
			Vector2(-1.0, -1.0).normalized()
		]
		for height in sample_heights:
			for direction in sample_directions:
				var sample_point := candidate + Vector3(
					direction.x * 0.33,
					height,
					direction.y * 0.33
				)
				var density: float = terrain_generator.call("_density_at", sample_point)
				if density > 0.04:
					return false

	# Also query the actual physics world so that other solid bodies and the
	# rebuilt concave cave collider are respected.
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = body_collision.shape
	query.transform = Transform3D(global_transform.basis, candidate) * body_collision.transform
	query.collision_mask = collision_mask
	query.collide_with_bodies = true
	query.collide_with_areas = false
	query.exclude = [get_rid()]
	query.margin = 0.0
	return get_world_3d().direct_space_state.intersect_shape(query, 8).is_empty()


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
	var endpoint := origin + direction.normalized() * WEAPON_RANGE

	var query := PhysicsRayQueryParameters3D.create(origin, endpoint)
	query.exclude = [get_rid()]
	query.collision_mask = 1
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		endpoint = hit.position
		var collider: Object = hit.get("collider")
		if collider != null:
			if collider.has_method("take_damage"):
				collider.call("take_damage", int(weapon["damage"]))
			# Every weapon also excavates rock on impact. The launcher has a
			# wider impact cut; scattergun and minigun cuts stay compact.
			if collider.has_method("dig"):
				_apply_weapon_terrain_impact(
					collider,
					hit.position,
					hit.normal,
					float(weapon["terrain_radius"])
				)

	_spawn_tracer(origin, endpoint)
	_emit_ammo()


func _apply_weapon_terrain_impact(
	collider: Object,
	hit_position: Vector3,
	hit_normal: Vector3,
	radius: float
) -> bool:
	if collider == null or not is_instance_valid(collider) or not collider.has_method("dig"):
		return false
	collider.call("dig", hit_position - hit_normal * 0.12, radius)
	return true


func _try_dig() -> void:
	if dig_timer > 0.0:
		return
	dig_timer = DIG_INTERVAL

	var origin := camera.global_position
	var endpoint := origin + (-camera.global_transform.basis.z) * DIG_RANGE
	var query := PhysicsRayQueryParameters3D.create(origin, endpoint)
	query.exclude = [get_rid()]
	query.collision_mask = 1
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return

	var collider: Object = hit.get("collider")
	if collider != null and collider.has_method("dig"):
		collider.call("dig", hit.position - hit.normal * 0.12, DIG_RADIUS)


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
	weapon_node.scale = Vector3.ONE * 0.42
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
