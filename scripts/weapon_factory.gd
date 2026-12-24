extends RefCounted
## Original TF2-inspired chunky weapon silhouettes, built from low-poly meshes.
## Materials are wood, blued steel, brass and olive enamel; no pink toy assets.

const STEEL := Color(0.105, 0.125, 0.145)
const STEEL_EDGE := Color(0.27, 0.30, 0.31)
const WOOD := Color(0.31, 0.17, 0.085)
const WOOD_LIGHT := Color(0.49, 0.30, 0.13)
const BRASS := Color(0.72, 0.50, 0.20)
const OLIVE := Color(0.23, 0.29, 0.16)
const RUBBER := Color(0.045, 0.052, 0.055)


static func build(weapon_index: int) -> Node3D:
	var root := Node3D.new()
	root.name = ["CaveCarver", "BurrowBuster", "MudMortar"][clampi(weapon_index, 0, 2)]
	match weapon_index:
		1:
			_build_shotgun(root)
		2:
			_build_launcher(root)
		_:
			_build_rifle(root)
	return root


static func _material(color: Color, metallic: float = 0.0) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.72
	material.metallic = metallic
	return material


static func _box(parent: Node3D, part_name: String, size: Vector3, position: Vector3, color: Color) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.name = part_name
	var mesh := BoxMesh.new()
	mesh.size = size
	part.mesh = mesh
	part.position = position
	part.material_override = _material(color, 0.12 if color == STEEL or color == STEEL_EDGE else 0.0)
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parent.add_child(part)
	return part


static func _cylinder(parent: Node3D, part_name: String, radius: float, length: float, position: Vector3, color: Color) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.name = part_name
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = length
	mesh.radial_segments = 12
	mesh.rings = 1
	part.mesh = mesh
	part.position = position
	part.rotation.x = PI * 0.5
	part.material_override = _material(color, 0.48 if color == BRASS or color == STEEL_EDGE else 0.10)
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parent.add_child(part)
	return part


static func _build_rifle(root: Node3D) -> void:
	_box(root, "WoodStock", Vector3(0.29, 0.23, 0.62), Vector3(0.0, -0.015, 0.39), WOOD)
	_box(root, "StockPlate", Vector3(0.30, 0.25, 0.07), Vector3(0.0, -0.015, 0.72), RUBBER)
	_box(root, "Receiver", Vector3(0.39, 0.31, 0.68), Vector3(0.0, 0.02, -0.18), STEEL)
	_box(root, "ReceiverPanel", Vector3(0.405, 0.13, 0.35), Vector3(0.0, 0.10, -0.22), OLIVE)
	_box(root, "WoodHandguard", Vector3(0.32, 0.21, 0.55), Vector3(0.0, -0.015, -0.70), WOOD_LIGHT)
	_cylinder(root, "LongBarrel", 0.067, 1.10, Vector3(0.0, 0.045, -1.20), STEEL_EDGE)
	_cylinder(root, "Muzzle", 0.095, 0.16, Vector3(0.0, 0.045, -1.82), STEEL)
	_cylinder(root, "BarrelBand", 0.085, 0.095, Vector3(0.0, 0.045, -0.88), BRASS)
	_box(root, "TopRail", Vector3(0.20, 0.07, 0.64), Vector3(0.0, 0.205, -0.39), STEEL_EDGE)
	_box(root, "RearSight", Vector3(0.12, 0.13, 0.12), Vector3(0.0, 0.29, -0.02), STEEL)
	_box(root, "FrontSight", Vector3(0.07, 0.14, 0.08), Vector3(0.0, 0.16, -1.60), STEEL)
	_box(root, "PistolGrip", Vector3(0.17, 0.35, 0.20), Vector3(0.0, -0.28, -0.09), WOOD)
	_box(root, "Magazine", Vector3(0.22, 0.34, 0.22), Vector3(0.0, -0.29, -0.42), OLIVE)
	_box(root, "TriggerGuard", Vector3(0.20, 0.045, 0.20), Vector3(0.0, -0.22, 0.10), BRASS)


static func _build_shotgun(root: Node3D) -> void:
	_box(root, "ShotgunStock", Vector3(0.32, 0.24, 0.70), Vector3(0.0, -0.01, 0.43), WOOD)
	_box(root, "StockButt", Vector3(0.34, 0.27, 0.09), Vector3(0.0, -0.01, 0.80), RUBBER)
	_box(root, "ShotgunReceiver", Vector3(0.45, 0.32, 0.54), Vector3(0.0, 0.015, -0.17), STEEL)
	_box(root, "ReceiverStripe", Vector3(0.46, 0.07, 0.28), Vector3(0.0, 0.15, -0.20), BRASS)
	_cylinder(root, "LeftBarrel", 0.092, 1.15, Vector3(-0.115, 0.045, -1.00), STEEL_EDGE)
	_cylinder(root, "RightBarrel", 0.092, 1.15, Vector3(0.115, 0.045, -1.00), STEEL_EDGE)
	_cylinder(root, "LeftMuzzle", 0.105, 0.12, Vector3(-0.115, 0.045, -1.64), STEEL)
	_cylinder(root, "RightMuzzle", 0.105, 0.12, Vector3(0.115, 0.045, -1.64), STEEL)
	_box(root, "WoodPump", Vector3(0.38, 0.20, 0.38), Vector3(0.0, -0.005, -0.72), WOOD_LIGHT)
	_box(root, "PumpGroove", Vector3(0.39, 0.035, 0.24), Vector3(0.0, 0.10, -0.75), WOOD)
	_box(root, "Grip", Vector3(0.18, 0.34, 0.20), Vector3(0.0, -0.29, -0.10), WOOD)
	_cylinder(root, "BarrelClamp", 0.14, 0.08, Vector3(0.0, 0.045, -1.28), BRASS)
	_box(root, "IronSight", Vector3(0.10, 0.13, 0.10), Vector3(0.0, 0.17, -1.52), STEEL)


static func _build_launcher(root: Node3D) -> void:
	_box(root, "LauncherStock", Vector3(0.35, 0.27, 0.58), Vector3(0.0, -0.01, 0.44), WOOD)
	_box(root, "LauncherReceiver", Vector3(0.48, 0.39, 0.58), Vector3(0.0, 0.01, -0.20), OLIVE)
	_box(root, "ReceiverArmor", Vector3(0.51, 0.16, 0.35), Vector3(0.0, 0.13, -0.24), STEEL)
	_cylinder(root, "LaunchTube", 0.18, 1.06, Vector3(0.0, 0.08, -0.94), STEEL_EDGE)
	_cylinder(root, "LaunchMuzzle", 0.215, 0.18, Vector3(0.0, 0.08, -1.56), STEEL)
	_cylinder(root, "MuzzleInner", 0.155, 0.025, Vector3(0.0, 0.08, -1.665), RUBBER)
	_cylinder(root, "TubeBandA", 0.205, 0.09, Vector3(0.0, 0.08, -0.52), BRASS)
	_cylinder(root, "TubeBandB", 0.205, 0.09, Vector3(0.0, 0.08, -1.34), BRASS)
	_cylinder(root, "PressureTank", 0.20, 0.42, Vector3(0.0, -0.26, -0.18), STEEL)
	_box(root, "PressureHandle", Vector3(0.17, 0.22, 0.18), Vector3(0.0, -0.34, -0.52), WOOD)
	_box(root, "PistolGrip", Vector3(0.19, 0.36, 0.20), Vector3(0.0, -0.29, 0.03), WOOD)
	_box(root, "TopSights", Vector3(0.15, 0.14, 0.15), Vector3(0.0, 0.29, -0.78), STEEL)
