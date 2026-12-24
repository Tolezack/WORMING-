extends Node3D
## A single continuous worm body driven by a Verlet-style spine.
## The visible body is one smooth tube, not a chain of separate balls.

@export var body_color: Color = Color(0.35, 0.72, 0.24, 1.0)
@export var visual_layer: int = 2

const POINT_COUNT := 19
const SPACING := 0.31
const RADIAL_SEGMENTS := 16
const BODY_HEIGHT := 0.72

var spine: Array[Vector3] = []
var previous_spine: Array[Vector3] = []
var elapsed := 0.0
var motion_amount := 0.0
var body_mesh: MeshInstance3D
var surface_mesh: ArrayMesh
var eye_material: StandardMaterial3D
var pupil_material: StandardMaterial3D
var mouth_material: StandardMaterial3D


func _ready() -> void:
	_build_materials()
	_build_visual_nodes()
	_reset_spine()


func set_motion(amount: float) -> void:
	motion_amount = clampf(amount, 0.0, 1.35)


func set_visual_layer(layer: int) -> void:
	visual_layer = clampi(layer, 1, 20)
	if body_mesh != null:
		body_mesh.layers = 1 << (visual_layer - 1)


func _physics_process(delta: float) -> void:
	var owner := get_parent() as CharacterBody3D
	if owner == null:
		return

	elapsed += delta
	if spine.size() != POINT_COUNT:
		_reset_spine()

	var head_anchor := owner.to_global(Vector3(0.0, BODY_HEIGHT, -0.20))
	spine[0] = head_anchor
	previous_spine[0] = head_anchor

	var side := owner.global_transform.basis.x.normalized()
	for i in range(1, POINT_COUNT):
		var current := spine[i]
		var velocity := (current - previous_spine[i]) * 0.92
		previous_spine[i] = current
		var wave := sin(elapsed * 8.2 - float(i) * 0.58)
		spine[i] = current + velocity + Vector3.DOWN * (2.8 * delta * delta)
		spine[i] += side * wave * motion_amount * delta * 0.85

	for iteration in range(6):
		spine[0] = head_anchor
		for i in range(1, POINT_COUNT):
			var link := spine[i] - spine[i - 1]
			var distance := link.length()
			if distance > 0.0001:
				spine[i] -= link * ((distance - SPACING) / distance)

	_clamp_spine_to_ground(owner)
	_update_body_mesh(owner)


func _reset_spine() -> void:
	spine.clear()
	previous_spine.clear()
	var owner := get_parent() as CharacterBody3D
	if owner == null:
		return
	for i in range(POINT_COUNT):
		var local_point := Vector3(0.0, BODY_HEIGHT, -0.20 + float(i) * SPACING)
		var world_point := owner.to_global(local_point)
		spine.append(world_point)
		previous_spine.append(world_point)


func _clamp_spine_to_ground(owner: CharacterBody3D) -> void:
	var state := owner.get_world_3d().direct_space_state
	for i in range(2, POINT_COUNT):
		var origin := spine[i] + Vector3.UP * 1.0
		var end := spine[i] - Vector3.UP * 1.65
		var query := PhysicsRayQueryParameters3D.create(origin, end)
		query.exclude = [owner.get_rid()]
		query.collision_mask = 1
		var hit := state.intersect_ray(query)
		if not hit.is_empty():
			var floor_position: Vector3 = hit["position"]
			spine[i].y = maxf(spine[i].y, floor_position.y + _radius_for_ring(i + 2) * 0.92)


func _build_materials() -> void:
	eye_material = StandardMaterial3D.new()
	eye_material.albedo_color = Color(0.97, 0.96, 0.88)
	eye_material.roughness = 0.28

	pupil_material = StandardMaterial3D.new()
	pupil_material.albedo_color = Color(0.025, 0.025, 0.02)
	pupil_material.roughness = 0.18

	mouth_material = StandardMaterial3D.new()
	mouth_material.albedo_color = body_color.darkened(0.55)
	mouth_material.roughness = 0.85


func _build_visual_nodes() -> void:
	body_mesh = MeshInstance3D.new()
	body_mesh.name = "ContinuousWormBody"
	body_mesh.layers = 1 << (visual_layer - 1)
	body_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	surface_mesh = ArrayMesh.new()
	body_mesh.mesh = surface_mesh

	var skin := StandardMaterial3D.new()
	skin.vertex_color_use_as_albedo = true
	skin.roughness = 0.82
	skin.cull_mode = BaseMaterial3D.CULL_DISABLED
	body_mesh.material_override = skin
	add_child(body_mesh)

	# Eyes and a small mouth belong to the head, not to separate body balls.
	for sign in [-1.0, 1.0]:
		var eye := MeshInstance3D.new()
		var eye_shape := SphereMesh.new()
		eye_shape.radius = 0.12
		eye_shape.height = 0.24
		eye.mesh = eye_shape
		eye.material_override = eye_material
		eye.position = Vector3(sign * 0.285, 0.98, -0.40)
		eye.layers = 1 << (visual_layer - 1)
		add_child(eye)

		var pupil := MeshInstance3D.new()
		var pupil_shape := SphereMesh.new()
		pupil_shape.radius = 0.058
		pupil_shape.height = 0.116
		pupil.mesh = pupil_shape
		pupil.material_override = pupil_material
		pupil.position = Vector3(sign * 0.285, 0.99, -0.505)
		pupil.layers = 1 << (visual_layer - 1)
		add_child(pupil)

	var mouth := MeshInstance3D.new()
	var mouth_shape := SphereMesh.new()
	mouth_shape.radius = 0.13
	mouth_shape.height = 0.055
	mouth.mesh = mouth_shape
	mouth.material_override = mouth_material
	mouth.position = Vector3(0.0, 0.70, -0.69)
	mouth.scale = Vector3(1.35, 0.35, 0.5)
	mouth.layers = 1 << (visual_layer - 1)
	add_child(mouth)


func _radius_for_ring(index: int) -> float:
	if index == 0:
		return 0.025
	if index == 1:
		return 0.31
	if index == 2:
		return 0.445
	var tail_t := clampf(float(index - 2) / float(POINT_COUNT - 1), 0.0, 1.0)
	return lerpf(0.425, 0.065, pow(tail_t, 1.35))


func _update_body_mesh(owner: CharacterBody3D) -> void:
	var centers: Array[Vector3] = []
	centers.append(owner.to_local(owner.to_global(Vector3(0.0, BODY_HEIGHT, -0.83))))
	centers.append(owner.to_local(owner.to_global(Vector3(0.0, BODY_HEIGHT, -0.53))))
	for point in spine:
		centers.append(owner.to_local(point))

	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	for ring in range(centers.size()):
		var tangent: Vector3
		if ring == 0:
			tangent = (centers[1] - centers[0]).normalized()
		elif ring == centers.size() - 1:
			tangent = (centers[ring] - centers[ring - 1]).normalized()
		else:
			tangent = (centers[ring + 1] - centers[ring - 1]).normalized()

		var side := tangent.cross(Vector3.UP).normalized()
		if side.length_squared() < 0.0001:
			side = Vector3.RIGHT
		var up := side.cross(tangent).normalized()
		var radius := _radius_for_ring(ring)
		var t := float(ring) / float(centers.size() - 1)

		for segment in range(RADIAL_SEGMENTS):
			var angle := TAU * float(segment) / float(RADIAL_SEGMENTS)
			var radial := side * cos(angle) + up * sin(angle)
			vertices.append(centers[ring] + radial * radius)
			normals.append(radial.normalized())
			var shade := 1.0
			if sin(angle) < -0.28:
				shade = 0.72
			elif sin(angle) > 0.68:
				shade = 1.08
			colors.append(body_color * shade)
			uvs.append(Vector2(float(segment) / float(RADIAL_SEGMENTS), t))

	for ring in range(centers.size() - 1):
		for segment in range(RADIAL_SEGMENTS):
			var next_segment := (segment + 1) % RADIAL_SEGMENTS
			var a := ring * RADIAL_SEGMENTS + segment
			var b := ring * RADIAL_SEGMENTS + next_segment
			var c := (ring + 1) * RADIAL_SEGMENTS + segment
			var d := (ring + 1) * RADIAL_SEGMENTS + next_segment
			indices.append_array(PackedInt32Array([a, b, c, b, d, c]))

	# Close the nose and tail rings so the worm is one sealed continuous skin.
	var head_cap_index := vertices.size()
	vertices.append(centers[0])
	normals.append((centers[0] - centers[1]).normalized())
	colors.append(body_color)
	uvs.append(Vector2.ZERO)
	for segment in range(RADIAL_SEGMENTS):
		var next_segment := (segment + 1) % RADIAL_SEGMENTS
		indices.append_array(PackedInt32Array([
			head_cap_index,
			next_segment,
			segment
		]))

	var tail_ring_start := (centers.size() - 1) * RADIAL_SEGMENTS
	var tail_cap_index := vertices.size()
	vertices.append(centers[centers.size() - 1])
	normals.append((centers[centers.size() - 1] - centers[centers.size() - 2]).normalized())
	colors.append(body_color.darkened(0.18))
	uvs.append(Vector2(0.0, 1.0))
	for segment in range(RADIAL_SEGMENTS):
		var next_segment := (segment + 1) % RADIAL_SEGMENTS
		indices.append_array(PackedInt32Array([
			tail_cap_index,
			tail_ring_start + segment,
			tail_ring_start + next_segment
		]))

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	surface_mesh.clear_surfaces()
	surface_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
