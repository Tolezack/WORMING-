extends CharacterBody3D
## The controlled character is the worm. FPS by default; V toggles a chase view.

signal health_changed(current: int, maximum: int)
signal ammo_changed(current: int, reserve: int, weapon_name: String)
signal died

const WORM_RIG = preload("res://scripts/worm_rig.gd")
const WEAPON_FACTORY = preload("res://scripts/weapon_factory.gd")
const SPEED := 7.2
const JUMP_VELOCITY := 6.8
const GRAVITY := 19.0
const MOUSE_SENSITIVITY := 0.0022
const WEAPONS := [
	{"name": "CAVE CARVER", "damage": 24, "rate": 0.21, "mag": 30, "reserve": 150, "reload": 1.45, "spread": 0.008},
	{"name": "BURROW BUSTER", "damage": 46, "rate": 0.68, "mag": 8, "reserve": 48, "reload": 1.75, "spread": 0.018},
	{"name": "MUD MORTAR", "damage": 82, "rate": 1.05, "mag": 4, "reserve": 24, "reload": 2.0, "spread": 0.025}
]

var health := 100
var maximum_health := 100
var current_weapon := 0
var ammo: Array[int] = [30, 8, 4]
var reserve_ammo: Array[int] = [150, 48, 24]
var fire_timer := 0.0
var dig_timer := 0.0
var reloading := false
var is_dead := false
var first_person := true
var spawn_position := Vector3(0.0, -17.0, 0.0)
var ignore_large_mouse_warp := true

var camera: Camera3D
var weapon_anchor: Node3D
var weapon_node: Node3D
var rig: Node3D


func _ready() -> void:
	name = "PlayerWorm"
	collision_layer = 1
	collision_mask = 1

	var collision_shape := CapsuleShape3D.new()
	collision_shape.radius = 0.45
	collision_shape.height = 0.96
	var collision := CollisionShape3D.new()
	collision.shape = collision_shape
	collision.position.y = 0.48
	add_child(collision)

	rig = WORM_RIG.new()
	rig.set("body_color", Color(0.35, 0.72, 0.24))
	rig.set("visual_layer", 2)
	add_child(rig)
	rig.call("set_visual_layer", 2)

	# Temporary world-space marker aligned with the player heading.
	var heading_marker := MeshInstance3D.new()
	heading_marker.name = "DEBUG_PLAYER_HEADING_MARKER"
	var heading_mesh := BoxMesh.new()
	heading_mesh.size = Vector3(2.4, 4.0, 1.2)
	heading_marker.mesh = heading_mesh
	heading_marker.position = Vector3(0.0, 0.4, -8.0)
	heading_marker.layers = 1
	var heading_material := StandardMaterial3D.new()
	heading_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	heading_material.albedo_color = Color(0.05, 0.3, 1.0)
	heading_marker.material_override = heading_material
	add_child(heading_marker)

	camera = Camera3D.new()
	camera.name = "WormFPSCamera"
	camera.position = Vector3(0.0, 1.02, -0.88)
	camera.current = true
	camera.cull_mask = 0xFFFFFFFF
	camera.fov = 88.0
	add_child(camera)

	weapon_anchor = Node3D.new()
	weapon_anchor.name = "WeaponViewModel"
	weapon_anchor.position = Vector3(0.43, -0.34, -0.78)
	camera.add_child(weapon_anchor)

	# Temporary camera-space marker used to diagnose world geometry visibility.
	var camera_marker := MeshInstance3D.new()
	camera_marker.name = "DEBUG_CAMERA_SPACE_MARKER"
	var camera_marker_mesh := BoxMesh.new()
	camera_marker_mesh.size = Vector3(0.6, 0.6, 0.6)
	camera_marker.mesh = camera_marker_mesh
	camera_marker.position = Vector3(0.0, 0.0, -5.0)
	var camera_marker_material := StandardMaterial3D.new()
	camera_marker_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	camera_marker_material.albedo_color = Color(1.0, 0.05, 0.03)
	camera_marker.material_override = camera_marker_material
	camera.add_child(camera_marker)

	_equip_weapon(0)
	_update_camera_mode()

	health_changed.emit(health, maximum_health)
	_emit_ammo()


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
		return

	if event.is_action_pressed("camera_toggle"):
		first_person = not first_person
		_update_camera_mode()
		return

	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		# X11 can emit a large warp delta when the cursor is first captured.
		# Ignore that single jump so the worm does not spawn looking away.
		if ignore_large_mouse_warp and event.relative.length() > 80.0:
			ignore_large_mouse_warp = false
			return
		ignore_large_mouse_warp = false
		rotate_y(-event.relative.x * MOUSE_SENSITIVITY)
		camera.rotate_x(-event.relative.y * MOUSE_SENSITIVITY)
		camera.rotation.x = clampf(camera.rotation.x, deg_to_rad(-82.0), deg_to_rad(65.0))

	if event.is_action_pressed("weapon_1"):
		switch_weapon(0)
	elif event.is_action_pressed("weapon_2"):
		switch_weapon(1)
	elif event.is_action_pressed("weapon_3"):
		switch_weapon(2)
	elif event.is_action_pressed("reload"):
		reload_weapon()
	elif event.is_action_pressed("dig"):
		_dig_ahead()


func _physics_process(delta: float) -> void:
	if is_dead:
		return

	fire_timer = maxf(0.0, fire_timer - delta)
	dig_timer = maxf(0.0, dig_timer - delta)

	var input_vector := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var move_direction := (transform.basis * Vector3(input_vector.x, 0.0, input_vector.y)).normalized()
	velocity.x = move_toward(velocity.x, move_direction.x * SPEED, 20.0 * delta)
	velocity.z = move_toward(velocity.z, move_direction.z * SPEED, 20.0 * delta)

	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	else:
		velocity.y = -0.45
		if Input.is_action_just_pressed("jump"):
			velocity.y = JUMP_VELOCITY

	move_and_slide()
	rig.call("set_motion", Vector2(velocity.x, velocity.z).length() / SPEED)

	if Input.is_action_pressed("fire") and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_try_fire()


func _update_camera_mode() -> void:
	if first_person:
		camera.position = Vector3(0.0, 1.45, -0.75)
		camera.rotation = Vector3.ZERO
		weapon_anchor.visible = true
	else:
		# Offset from behind and to the side: the worm is seen in profile,
		# rather than looking straight down its own tail.
		camera.position = Vector3(4.2, 2.8, 5.0)
		camera.rotation = Vector3(deg_to_rad(-17.0), deg_to_rad(40.0), 0.0)
		weapon_anchor.visible = false


func _try_fire() -> void:
	if fire_timer > 0.0 or reloading:
		return
	var weapon: Dictionary = WEAPONS[current_weapon]
	if ammo[current_weapon] <= 0:
		reload_weapon()
		return

	fire_timer = float(weapon["rate"])
	ammo[current_weapon] -= 1
	var origin := camera.global_position
	var direction := -camera.global_transform.basis.z
	var spread := float(weapon["spread"])
	direction += camera.global_transform.basis.x * randf_range(-spread, spread)
	direction += camera.global_transform.basis.y * randf_range(-spread, spread)
	var endpoint := origin + direction.normalized() * 100.0

	var query := PhysicsRayQueryParameters3D.create(origin, endpoint)
	query.exclude = [get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		endpoint = hit["position"]
	_spawn_tracer(origin, endpoint)
	_emit_ammo()


func _dig_ahead() -> void:
	if dig_timer > 0.0:
		return
	dig_timer = 0.34
	var origin := camera.global_position
	var endpoint := origin + (-camera.global_transform.basis.z) * 9.0
	var query := PhysicsRayQueryParameters3D.create(origin, endpoint)
	query.exclude = [get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return

	var collider: Object = hit.get("collider")
	if collider == null or not collider.has_method("get_meta"):
		return
	if collider.has_meta("terrain_node"):
		var terrain: Object = collider.get_meta("terrain_node")
		if is_instance_valid(terrain) and terrain.has_method("dig_at"):
			terrain.call("dig_at", hit["position"], 2.7)


func _spawn_tracer(from: Vector3, to: Vector3) -> void:
	var immediate := ImmediateMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(1.0, 0.72, 0.28, 0.9)
	material.no_depth_test = true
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
	var missing: int = magazine_size - ammo[current_weapon]
	if missing <= 0 or reserve_ammo[current_weapon] <= 0:
		return
	reloading = true
	get_tree().create_timer(float(weapon["reload"])).timeout.connect(_finish_reload)


func _finish_reload() -> void:
	var magazine_size: int = int(WEAPONS[current_weapon]["mag"])
	var amount: int = mini(magazine_size - ammo[current_weapon], reserve_ammo[current_weapon])
	ammo[current_weapon] += amount
	reserve_ammo[current_weapon] -= amount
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
	weapon_node = WEAPON_FACTORY.build(index)
	weapon_anchor.add_child(weapon_node)


func _emit_ammo() -> void:
	var weapon: Dictionary = WEAPONS[current_weapon]
	ammo_changed.emit(ammo[current_weapon], reserve_ammo[current_weapon], String(weapon["name"]))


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
	get_tree().create_timer(1.2).timeout.connect(_respawn)


func _respawn() -> void:
	global_position = spawn_position
	health = maximum_health
	is_dead = false
	health_changed.emit(health, maximum_health)
