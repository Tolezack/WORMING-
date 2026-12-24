extends Node3D
## Original, chunky TF2-inspired weapon silhouette: painted steel, dark iron,
## warm wood and brass. No pink toy material or third-party mesh dependency.

var variant: int = 0

var metal: StandardMaterial3D
var dark_iron: StandardMaterial3D
var wood: StandardMaterial3D
var wood_light: StandardMaterial3D
var brass: StandardMaterial3D
var team_red: StandardMaterial3D
var black: StandardMaterial3D


func _ready() -> void:
	_make_materials()
	_build_weapon()


func set_variant(index: int) -> void:
	variant = clampi(index, 0, 2)


func _make_materials() -> void:
	metal = _material(Color(0.27, 0.30, 0.31), 0.58, 0.18)
	dark_iron = _material(Color(0.075, 0.085, 0.09), 0.42, 0.25)
	wood = _material(Color(0.34, 0.17, 0.075), 0.82, 0.0)
	wood_light = _material(Color(0.53, 0.29, 0.12), 0.78, 0.0)
	brass = _material(Color(0.64, 0.43, 0.16), 0.36, 0.55)
	team_red = _material(Color(0.48, 0.105, 0.075), 0.62, 0.12)
	black = _material(Color(0.025, 0.028, 0.03), 0.3, 0.2)


func _material(color: Color, roughness_value: float, metallic_value: float) -> StandardMaterial3D:
	var result := StandardMaterial3D.new()
	result.albedo_color = color
	result.roughness = roughness_value
	result.metallic = metallic_value
	return result


func _build_weapon() -> void:
	# Shared receiver and furniture.
	_box("Receiver", Vector3(0.31, 0.25, 0.52), Vector3(0.0, -0.015, -0.25), metal)
	_box("ReceiverTop", Vector3(0.22, 0.065, 0.40), Vector3(0.0, 0.135, -0.29), dark_iron)
	_box("WoodStock", Vector3(0.23, 0.19, 0.43), Vector3(0.0, -0.035, 0.22), wood)
	_box("StockGripPanel", Vector3(0.245, 0.055, 0.25), Vector3(0.0, -0.045, 0.19), wood_light)
	_box("ButtPlate", Vector3(0.255, 0.235, 0.075), Vector3(0.0, -0.035, 0.455), dark_iron)
	_box("PistolGrip", Vector3(0.15, 0.29, 0.18), Vector3(0.0, -0.225, -0.015), wood, Vector3(deg_to_rad(-12.0), 0.0, 0.0))
	_box("GripBase", Vector3(0.17, 0.055, 0.20), Vector3(0.0, -0.37, 0.0), dark_iron)
	_box("RedTeamBadge", Vector3(0.025, 0.105, 0.18), Vector3(0.163, 0.0, -0.25), team_red)
	_cylinder("TriggerGuard", 0.082, 0.025, Vector3(0.0, -0.19, -0.18), dark_iron, PI * 0.5)

	if variant == 0:
		_build_scattergun()
	elif variant == 1:
		_build_launcher()
	else:
		_build_minigun()


func _build_scattergun() -> void:
	_cylinder("ScattergunBarrel", 0.075, 0.72, Vector3(0.0, 0.055, -0.79), dark_iron, PI * 0.5)
	_cylinder("BarrelMuzzle", 0.105, 0.12, Vector3(0.0, 0.055, -1.19), metal, PI * 0.5)
	_cylinder("MuzzleBore", 0.064, 0.012, Vector3(0.0, 0.055, -1.255), black, PI * 0.5)
	_box("WoodPump", Vector3(0.25, 0.14, 0.26), Vector3(0.0, -0.035, -0.68), wood_light)
	_box("PumpBand", Vector3(0.265, 0.025, 0.06), Vector3(0.0, -0.035, -0.78), brass)
	_cylinder("FrontSight", 0.018, 0.095, Vector3(0.0, 0.145, -1.04), brass, 0.0)
	_cylinder("RearSight", 0.02, 0.065, Vector3(0.0, 0.18, -0.37), dark_iron, 0.0)
	_box("ShellPort", Vector3(0.025, 0.10, 0.19), Vector3(-0.165, 0.0, -0.20), dark_iron)
	_cylinder("ShellRim", 0.045, 0.025, Vector3(-0.19, 0.0, -0.20), brass, PI * 0.5)


func _build_launcher() -> void:
	_cylinder("LauncherTube", 0.145, 0.88, Vector3(0.0, 0.065, -0.72), dark_iron, PI * 0.5)
	_cylinder("LauncherMuzzle", 0.19, 0.15, Vector3(0.0, 0.065, -1.21), metal, PI * 0.5)
	_cylinder("LauncherBore", 0.13, 0.016, Vector3(0.0, 0.065, -1.292), black, PI * 0.5)
	_cylinder("AmmoDrum", 0.205, 0.35, Vector3(-0.22, -0.08, -0.22), wood, PI * 0.5)
	_cylinder("AmmoDrumCap", 0.13, 0.025, Vector3(-0.22, -0.08, -0.415), brass, PI * 0.5)
	_box("LauncherForegrip", Vector3(0.28, 0.18, 0.24), Vector3(0.0, -0.105, -0.72), wood_light)
	_box("RearHammer", Vector3(0.07, 0.12, 0.12), Vector3(0.0, 0.19, -0.16), brass)


func _build_minigun() -> void:
	_box("MinigunHousing", Vector3(0.39, 0.31, 0.42), Vector3(0.0, 0.0, -0.34), metal)
	_cylinder("AmmoDrum", 0.22, 0.29, Vector3(-0.25, -0.10, -0.30), dark_iron, PI * 0.5)
	_cylinder("AmmoDrumHub", 0.09, 0.035, Vector3(-0.25, -0.10, -0.47), brass, PI * 0.5)
	for side in [-1.0, 0.0, 1.0]:
		var barrel_pos := Vector3(side * 0.115, 0.075, -0.80)
		_cylinder("RotatingBarrel", 0.052, 0.78, barrel_pos, dark_iron, PI * 0.5)
		_cylinder("BarrelTip", 0.068, 0.10, barrel_pos + Vector3(0.0, 0.0, -0.44), brass, PI * 0.5)
	_box("CarryHandle", Vector3(0.08, 0.20, 0.27), Vector3(0.0, 0.245, -0.24), wood)


func _box(part_name: String, size: Vector3, local_position: Vector3, material: Material, local_rotation: Vector3 = Vector3.ZERO) -> void:
	var instance := MeshInstance3D.new()
	instance.name = part_name
	var mesh := BoxMesh.new()
	mesh.size = size
	instance.mesh = mesh
	instance.material_override = material
	instance.position = local_position
	instance.rotation = local_rotation
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(instance)


func _cylinder(part_name: String, radius: float, length: float, local_position: Vector3, material: Material, rotation_x: float) -> void:
	var instance := MeshInstance3D.new()
	instance.name = part_name
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = length
	mesh.radial_segments = 18
	mesh.rings = 2
	instance.mesh = mesh
	instance.material_override = material
	instance.position = local_position
	instance.rotation.x = rotation_x
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(instance)
