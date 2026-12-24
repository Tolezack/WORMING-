extends Node3D
## A single continuous, skinned worm body driven by an eight-bone spine.
## The body is one tapered tube mesh, not a stack of spheres/capsules.

@export var body_color: Color = Color(0.31, 0.76, 0.24, 1.0)
@export_range(1, 20) var visual_layer: int = 1

const SEGMENTS := 8
const BONE_SPACING := 0.52
const BODY_START_Z := -0.48
const BODY_END_Z := 4.05
const RING_COUNT := 52
const RADIAL_COUNT := 20

var skeleton: Skeleton3D
var body_mesh_instance: MeshInstance3D
var body_material: StandardMaterial3D
var belly_material: StandardMaterial3D


func _ready() -> void:
	_build_materials()
	_build_spine()
	_build_continuous_body()
	_build_face()


func set_motion(amount: float) -> void:
	var intensity := clampf(amount, 0.0, 1.0)
	for i in range(SEGMENTS):
		var phase := float(i) * 0.70
		var wave := sin(Time.get_ticks_msec() * 0.006 + phase)
		var yaw := wave * (0.018 + intensity * 0.19)
		var roll := cos(Time.get_ticks_msec() * 0.004 + phase) * (0.01 + intensity * 0.045)
		skeleton.set_bone_pose_rotation(
			i,
			Quaternion(Vector3.UP, yaw) * Quaternion(Vector3.FORWARD, roll)
		)


func set_visual_layer(layer: int) -> void:
	visual_layer = clampi(layer, 1, 20)
	if body_mesh_instance != null:
		body_mesh_instance.layers = 1 << (visual_layer - 1)


func _build_materials() -> void:
	body_material = StandardMaterial3D.new()
	body_material.albedo_color = Color.WHITE
	body_material.vertex_color_use_as_albedo = true
	body_material.roughness = 0.78
	body_material.metallic = 0.0

	belly_material = StandardMaterial3D.new()
	belly_material.albedo_color = body_color.lightened(0.22)
	belly_material.roughness = 0.86


func _build_spine() -> void:
	skeleton = Skeleton3D.new()
	skeleton.name = "WormSpine"
	add_child(skeleton)

	for i in range(SEGMENTS):
		var bone_index := skeleton.add_bone("spine_%02d" % i)
		if i > 0:
			skeleton.set_bone_parent(bone_index, i - 1)
			skeleton.set_bone_rest(
				bone_index,
				Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, BONE_SPACING))
			)


func _build_continuous_body() -> void:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var bone_indices := PackedInt32Array()
	var bone_weights := PackedFloat32Array()
	var indices := PackedInt32Array()

	for ring in range(RING_COUNT):
		var t := float(ring) / float(RING_COUNT - 1)
		var z := lerpf(BODY_START_Z, BODY_END_Z, t)
		var radius := _body_radius(t)

		for side in range(RADIAL_COUNT):
			var angle := TAU * float(side) / float(RADIAL_COUNT)
			var radial := Vector3(cos(angle), sin(angle), 0.0)
			var vertex := Vector3(radial.x * radius, radial.y * radius, z)
			vertices.append(vertex)
			normals.append(Vector3(radial.x, radial.y, 0.0).normalized())
			uvs.append(Vector2(float(side) / float(RADIAL_COUNT), t))

			var color := body_color
			if radial.y < -0.48:
				color = body_color.lightened(0.24)
			elif radial.y > 0.75:
				color = body_color.darkened(0.07)
			colors.append(color)

			var bone_position := clampf(
				(z - BODY_START_Z) / BONE_SPACING,
				0.0,
				float(SEGMENTS - 1)
			)
			var lower_bone: int = floori(bone_position)
			var upper_bone: int = mini(lower_bone + 1, SEGMENTS - 1)
			var blend := bone_position - float(lower_bone)
			if lower_bone == upper_bone:
				blend = 0.0

			bone_indices.append(lower_bone)
			bone_indices.append(upper_bone)
			bone_indices.append(0)
			bone_indices.append(0)
			bone_weights.append(1.0 - blend)
			bone_weights.append(blend)
			bone_weights.append(0.0)
			bone_weights.append(0.0)

	for ring in range(RING_COUNT - 1):
		for side in range(RADIAL_COUNT):
			var next_side := (side + 1) % RADIAL_COUNT
			var a := ring * RADIAL_COUNT + side
			var b := ring * RADIAL_COUNT + next_side
			var c := (ring + 1) * RADIAL_COUNT + side
			var d := (ring + 1) * RADIAL_COUNT + next_side
			indices.append_array(PackedInt32Array([a, b, c, b, d, c]))

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_BONES] = bone_indices
	arrays[Mesh.ARRAY_WEIGHTS] = bone_weights
	arrays[Mesh.ARRAY_INDEX] = indices

	var body_mesh := ArrayMesh.new()
	body_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	body_mesh.surface_set_material(0, body_material)

	var skin := Skin.new()
	for i in range(SEGMENTS):
		skin.add_bind(i, skeleton.get_bone_global_rest(i).affine_inverse())

	body_mesh_instance = MeshInstance3D.new()
	body_mesh_instance.name = "ContinuousWormBody"
	body_mesh_instance.mesh = body_mesh
	body_mesh_instance.skin = skin
	body_mesh_instance.skeleton = NodePath("../WormSpine")
	body_mesh_instance.layers = 1 << (visual_layer - 1)
	body_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(body_mesh_instance)


func _body_radius(t: float) -> float:
	var head_bulge := 0.13 * exp(-pow(t / 0.14, 2.0))
	var tail_taper := 1.0
	if t > 0.72:
		tail_taper = lerpf(1.0, 0.12, pow((t - 0.72) / 0.28, 1.35))
	return (0.34 + head_bulge) * tail_taper


func _build_face() -> void:
	var attachment := BoneAttachment3D.new()
	attachment.name = "HeadDetails"
	attachment.bone_name = "spine_00"
	skeleton.add_child(attachment)

	var white := StandardMaterial3D.new()
	white.albedo_color = Color(0.98, 0.97, 0.86)
	white.roughness = 0.32

	var black := StandardMaterial3D.new()
	black.albedo_color = Color(0.025, 0.028, 0.035)
	black.roughness = 0.2

	var highlight := StandardMaterial3D.new()
	highlight.albedo_color = Color.WHITE
	highlight.emission_enabled = true
	highlight.emission = Color(0.35, 0.35, 0.30)
	highlight.emission_energy_multiplier = 0.25

	for side in [-1.0, 1.0]:
		var eye := MeshInstance3D.new()
		var eye_mesh := SphereMesh.new()
		eye_mesh.radius = 0.145
		eye_mesh.height = 0.29
		eye_mesh.radial_segments = 20
		eye_mesh.rings = 10
		eye.mesh = eye_mesh
		eye.material_override = white
		eye.position = Vector3(side * 0.205, 0.205, -0.305)
		eye.layers = 1 << (visual_layer - 1)
		eye.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		attachment.add_child(eye)

		var pupil := MeshInstance3D.new()
		var pupil_mesh := SphereMesh.new()
		pupil_mesh.radius = 0.071
		pupil_mesh.height = 0.142
		pupil.mesh = pupil_mesh
		pupil.material_override = black
		pupil.position = Vector3(side * 0.205, 0.215, -0.432)
		pupil.layers = 1 << (visual_layer - 1)
		attachment.add_child(pupil)

		var glint := MeshInstance3D.new()
		var glint_mesh := SphereMesh.new()
		glint_mesh.radius = 0.024
		glint_mesh.height = 0.048
		glint.mesh = glint_mesh
		glint.material_override = highlight
		glint.position = Vector3(side * 0.225 - 0.025, 0.245, -0.488)
		glint.layers = 1 << (visual_layer - 1)
		attachment.add_child(glint)

	var mouth := MeshInstance3D.new()
	var mouth_mesh := SphereMesh.new()
	mouth_mesh.radius = 0.12
	mouth_mesh.height = 0.055
	mouth.mesh = mouth_mesh
	mouth.scale = Vector3(1.25, 0.36, 0.6)
	mouth.position = Vector3(0.0, -0.245, -0.405)
	mouth.material_override = black
	mouth.layers = 1 << (visual_layer - 1)
	attachment.add_child(mouth)
