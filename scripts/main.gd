extends Node3D
## WORMING! arena bootstrap: procedural 3D-noise terrain, props, bots and HUD.

const TERRAIN = preload("res://scripts/terrain_generator.gd")
const PLAYER = preload("res://scripts/player.gd")
const BOT = preload("res://scripts/bot.gd")

var player: CharacterBody3D
var health_label: Label
var ammo_label: Label
var score_label: Label
var title_label: Label
var kills := 0
var bot_count := 0


func _ready() -> void:
	_setup_input()
	_setup_environment()
	_build_arena()
	_spawn_player()
	_spawn_bots()
	_create_hud()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _process(_delta: float) -> void:
	if score_label != null:
		score_label.text = "ELIMINATIONS  %02d" % kills


func _setup_input() -> void:
	_add_key_action("move_forward", KEY_W)
	_add_key_action("move_back", KEY_S)
	_add_key_action("move_left", KEY_A)
	_add_key_action("move_right", KEY_D)
	_add_key_action("jump", KEY_SPACE)
	_add_key_action("reload", KEY_R)
	_add_key_action("weapon_1", KEY_1)
	_add_key_action("weapon_2", KEY_2)
	_add_key_action("weapon_3", KEY_3)
	_add_key_action("pause", KEY_ESCAPE)
	if not InputMap.has_action("fire"):
		InputMap.add_action("fire")
	var mouse_event := InputEventMouseButton.new()
	mouse_event.button_index = MOUSE_BUTTON_LEFT
	InputMap.action_add_event("fire", mouse_event)


func _add_key_action(action_name: String, keycode: Key) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	InputMap.action_add_event(action_name, event)


func _setup_environment() -> void:
	var environment_node := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_material := ProceduralSkyMaterial.new()
	sky_material.sky_top_color = Color(0.12, 0.19, 0.31)
	sky_material.sky_horizon_color = Color(0.58, 0.43, 0.31)
	sky_material.ground_bottom_color = Color(0.08, 0.07, 0.09)
	sky_material.ground_horizon_color = Color(0.35, 0.25, 0.20)
	sky.sky_material = sky_material
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.62, 0.66, 0.76)
	environment.ambient_light_energy = 0.65
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment_node.environment = environment
	add_child(environment_node)

	var sunlight := DirectionalLight3D.new()
	sunlight.rotation_degrees = Vector3(-48.0, -32.0, 0.0)
	sunlight.light_color = Color(1.0, 0.82, 0.64)
	sunlight.light_energy = 1.1
	sunlight.shadow_enabled = true
	add_child(sunlight)


func _build_arena() -> void:
	var terrain: Node3D = TERRAIN.new()
	terrain.name = "Noise3D_Cavern_Arena"
	add_child(terrain)
	terrain.generate(20261224)

	_add_box("Spawn_Platform", Vector3(0.0, 3.45, 0.0), Vector3(13.0, 1.0, 13.0), Color(0.25, 0.30, 0.34))
	_add_box("North_Ramp", Vector3(0.0, 2.5, -10.0), Vector3(5.0, 0.7, 8.0), Color(0.36, 0.28, 0.19), Vector3(-0.18, 0.0, 0.0))
	_add_box("South_Ramp", Vector3(0.0, 2.5, 10.0), Vector3(5.0, 0.7, 8.0), Color(0.36, 0.28, 0.19), Vector3(0.18, 0.0, 0.0))

	for i in range(8):
		var angle := TAU * float(i) / 8.0
		var x := cos(angle) * 17.0
		var z := sin(angle) * 17.0
		var height := 2.0 + float(i % 3) * 0.7
		_add_box("Arena_Rock_%02d" % i, Vector3(x, height, z), Vector3(2.2, 3.4, 2.0), Color(0.28, 0.23, 0.20), Vector3(0.0, angle, 0.12))

	for i in range(6):
		var pos := Vector3(-13.0 + float(i % 3) * 13.0, 5.8, -13.0 + float(i / 3) * 26.0)
		_add_crystal(pos, Color(0.25, 0.85, 0.72) if i % 2 == 0 else Color(0.95, 0.45, 0.18))

	_add_box("North_Wall", Vector3(0.0, 7.0, -23.0), Vector3(48.0, 14.0, 1.0), Color(0.18, 0.17, 0.19))
	_add_box("South_Wall", Vector3(0.0, 7.0, 23.0), Vector3(48.0, 14.0, 1.0), Color(0.18, 0.17, 0.19))
	_add_box("East_Wall", Vector3(23.0, 7.0, 0.0), Vector3(1.0, 14.0, 48.0), Color(0.18, 0.17, 0.19))
	_add_box("West_Wall", Vector3(-23.0, 7.0, 0.0), Vector3(1.0, 14.0, 48.0), Color(0.18, 0.17, 0.19))


func _add_box(box_name: String, position: Vector3, size: Vector3, color: Color, rotation: Vector3 = Vector3.ZERO) -> void:
	var body := StaticBody3D.new()
	body.name = box_name
	body.position = position
	body.rotation = rotation
	body.collision_layer = 1
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)

	var visual := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	visual.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.9
	visual.material_override = material
	body.add_child(visual)
	add_child(body)


func _add_crystal(position: Vector3, color: Color) -> void:
	var crystal := MeshInstance3D.new()
	var mesh := PrismMesh.new()
	mesh.size = Vector3(0.75, 2.2, 0.75)
	crystal.mesh = mesh
	crystal.position = position
	crystal.rotation_degrees = Vector3(0.0, randf_range(0.0, 360.0), 0.0)
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.emission_enabled = true
	material.emission = color
	material.emission_energy_multiplier = 1.4
	crystal.material_override = material
	add_child(crystal)

	var light := OmniLight3D.new()
	light.position = position + Vector3(0.0, 0.6, 0.0)
	light.light_color = color
	light.light_energy = 0.8
	light.omni_range = 8.0
	add_child(light)


func _spawn_player() -> void:
	player = PLAYER.new()
	player.position = Vector3(0.0, 5.1, 0.0)
	player.spawn_position = player.position
	add_child(player)
	player.health_changed.connect(_on_health_changed)
	player.ammo_changed.connect(_on_ammo_changed)
	player.died.connect(_on_player_died)


func _spawn_bots() -> void:
	var positions := [
		Vector3(-12.0, 9.0, -11.0),
		Vector3(12.0, 9.0, -11.0),
		Vector3(-12.0, 9.0, 11.0),
		Vector3(12.0, 9.0, 11.0)
	]
	for i in range(positions.size()):
		var bot: CharacterBody3D = BOT.new()
		bot.position = positions[i]
		add_child(bot)
		bot.set_target(player)
		bot.died.connect(_on_bot_died)
		bot_count += 1


func _create_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HUD"
	add_child(layer)

	title_label = Label.new()
	title_label.text = "WORMING!"
	title_label.position = Vector2(24.0, 18.0)
	title_label.add_theme_font_size_override("font_size", 31)
	title_label.add_theme_color_override("font_color", Color(0.88, 0.95, 0.64))
	layer.add_child(title_label)

	score_label = Label.new()
	score_label.position = Vector2(25.0, 61.0)
	score_label.add_theme_font_size_override("font_size", 17)
	score_label.add_theme_color_override("font_color", Color(0.9, 0.92, 0.94))
	layer.add_child(score_label)

	health_label = Label.new()
	health_label.position = Vector2(25.0, 650.0)
	health_label.add_theme_font_size_override("font_size", 24)
	health_label.add_theme_color_override("font_color", Color(0.5, 1.0, 0.55))
	layer.add_child(health_label)

	ammo_label = Label.new()
	ammo_label.position = Vector2(865.0, 640.0)
	ammo_label.size = Vector2(390.0, 55.0)
	ammo_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ammo_label.add_theme_font_size_override("font_size", 22)
	ammo_label.add_theme_color_override("font_color", Color(1.0, 0.88, 0.52))
	layer.add_child(ammo_label)

	var help := Label.new()
	help.text = "WASD mover  •  SPACE pular  •  MOUSE mirar/atirar  •  R recarregar  •  1/2/3 trocar arma  •  ESC liberar mouse"
	help.position = Vector2(245.0, 18.0)
	help.size = Vector2(1010.0, 28.0)
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	help.add_theme_font_size_override("font_size", 13)
	help.add_theme_color_override("font_color", Color(0.72, 0.77, 0.83))
	layer.add_child(help)

	var crosshair := Control.new()
	crosshair.name = "Crosshair"
	crosshair.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	layer.add_child(crosshair)
	for rect_data in [
		[Vector2(-1.0, -12.0), Vector2(2.0, 8.0)],
		[Vector2(-1.0, 4.0), Vector2(2.0, 8.0)],
		[Vector2(-12.0, -1.0), Vector2(8.0, 2.0)],
		[Vector2(4.0, -1.0), Vector2(8.0, 2.0)]
	]:
		var rect := ColorRect.new()
		rect.position = rect_data[0]
		rect.size = rect_data[1]
		rect.color = Color(0.95, 0.96, 0.84, 0.95)
		crosshair.add_child(rect)

	_on_health_changed(100, 100)
	_on_ammo_changed(24, 120, "SPLATTER")


func _on_health_changed(current: int, maximum: int) -> void:
	if health_label != null:
		health_label.text = "♥  %03d / %03d" % [current, maximum]


func _on_ammo_changed(current: int, reserve: int, weapon_name: String) -> void:
	if ammo_label != null:
		ammo_label.text = "%s    %02d  /  %03d" % [weapon_name, current, reserve]


func _on_bot_died() -> void:
	kills += 1


func _on_player_died() -> void:
	if title_label != null:
		title_label.text = "SPLATTED!  respawning..."
		get_tree().create_timer(1.6).timeout.connect(func(): title_label.text = "WORMING!")
