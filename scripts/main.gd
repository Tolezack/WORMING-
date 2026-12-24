extends Node3D
## WORMING! - you are the worm. No bots, arena platforms or forced enemies.

const TERRAIN = preload("res://scripts/terrain_generator.gd")
const PLAYER = preload("res://scripts/player.gd")

var terrain_generator: Node3D
var player
var health_label: Label
var ammo_label: Label
var title_label: Label


func _ready() -> void:
	_setup_input()
	_setup_environment()
	_build_world()
	_spawn_player()
	_create_hud()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _process(_delta: float) -> void:
	if is_instance_valid(player) and is_instance_valid(terrain_generator):
		terrain_generator.call("set_focus", player.global_position)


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
	_add_key_action("toggle_view", KEY_V)
	_add_mouse_action("fire", MOUSE_BUTTON_LEFT)
	_add_mouse_action("dig", MOUSE_BUTTON_RIGHT)


func _add_key_action(action_name: String, keycode: Key) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	if not InputMap.action_has_event(action_name, event):
		InputMap.action_add_event(action_name, event)


func _add_mouse_action(action_name: String, button: MouseButton) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
	var event := InputEventMouseButton.new()
	event.button_index = button
	if not InputMap.action_has_event(action_name, event):
		InputMap.action_add_event(action_name, event)


func _setup_environment() -> void:
	var environment_node := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_SKY

	var sky := Sky.new()
	var sky_material := ProceduralSkyMaterial.new()
	sky_material.sky_top_color = Color(0.075, 0.12, 0.20)
	sky_material.sky_horizon_color = Color(0.36, 0.31, 0.25)
	sky_material.ground_bottom_color = Color(0.035, 0.03, 0.025)
	sky_material.ground_horizon_color = Color(0.22, 0.17, 0.12)
	sky.sky_material = sky_material
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.57, 0.59, 0.61)
	environment.ambient_light_energy = 0.55
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment_node.environment = environment
	add_child(environment_node)

	var sunlight := DirectionalLight3D.new()
	sunlight.name = "CavernEntranceSunlight"
	sunlight.rotation_degrees = Vector3(-48.0, -32.0, 0.0)
	sunlight.light_color = Color(1.0, 0.82, 0.63)
	sunlight.light_energy = 1.0
	sunlight.shadow_enabled = true
	sunlight.directional_shadow_max_distance = 90.0
	add_child(sunlight)


func _build_world() -> void:
	terrain_generator = TERRAIN.new()
	terrain_generator.name = "Large_3D_Noise_Cavern_World"
	add_child(terrain_generator)
	terrain_generator.call("generate", 20261224)


func _spawn_player() -> void:
	player = PLAYER.new()
	var spawn_x := 6.0
	var spawn_z := 6.0
	var ground_height: float = terrain_generator.call("get_surface_height", spawn_x, spawn_z)
	player.position = Vector3(spawn_x, ground_height + 0.14, spawn_z)
	player.spawn_position = player.position
	add_child(player)
	# Create the spawn chunk immediately so the worm has solid ground on frame one.
	terrain_generator.call("set_focus", player.global_position)
	player.health_changed.connect(_on_health_changed)
	player.ammo_changed.connect(_on_ammo_changed)
	player.died.connect(_on_player_died)


func _create_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HUD"
	add_child(layer)

	title_label = Label.new()
	title_label.text = "WORMING!"
	title_label.position = Vector2(24.0, 16.0)
	title_label.add_theme_font_size_override("font_size", 32)
	title_label.add_theme_color_override("font_color", Color(0.84, 0.94, 0.53))
	layer.add_child(title_label)

	var subtitle := Label.new()
	subtitle.text = "CAVERN FRONTIER"
	subtitle.position = Vector2(26.0, 54.0)
	subtitle.add_theme_font_size_override("font_size", 13)
	subtitle.add_theme_color_override("font_color", Color(0.79, 0.77, 0.68))
	layer.add_child(subtitle)

	var help := Label.new()
	help.text = "WASD MOVE   SPACE JUMP   LMB FIRE   RMB DIG   R RELOAD   1 / 2 / 3 WEAPONS   V BODY VIEW   ESC CURSOR"
	help.position = Vector2(250.0, 22.0)
	help.size = Vector2(1000.0, 26.0)
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	help.add_theme_font_size_override("font_size", 13)
	help.add_theme_color_override("font_color", Color(0.79, 0.82, 0.79))
	layer.add_child(help)

	health_label = Label.new()
	health_label.position = Vector2(25.0, 648.0)
	health_label.add_theme_font_size_override("font_size", 25)
	health_label.add_theme_color_override("font_color", Color(0.62, 1.0, 0.54))
	layer.add_child(health_label)

	ammo_label = Label.new()
	ammo_label.position = Vector2(820.0, 642.0)
	ammo_label.size = Vector2(430.0, 52.0)
	ammo_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ammo_label.add_theme_font_size_override("font_size", 23)
	ammo_label.add_theme_color_override("font_color", Color(0.92, 0.80, 0.49))
	layer.add_child(ammo_label)

	var crosshair := Control.new()
	crosshair.name = "Crosshair"
	crosshair.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	layer.add_child(crosshair)
	for rect_data in [
		[Vector2(-1.0, -10.0), Vector2(2.0, 7.0)],
		[Vector2(-1.0, 3.0), Vector2(2.0, 7.0)],
		[Vector2(-10.0, -1.0), Vector2(7.0, 2.0)],
		[Vector2(3.0, -1.0), Vector2(7.0, 2.0)]
	]:
		var rect := ColorRect.new()
		rect.position = rect_data[0]
		rect.size = rect_data[1]
		rect.color = Color(0.96, 0.95, 0.79, 0.95)
		crosshair.add_child(rect)

	_on_health_changed(100, 100)
	_on_ammo_changed(24, 120, "SCATTERGUN")


func _on_health_changed(current: int, maximum: int) -> void:
	if health_label != null:
		health_label.text = "♥  %03d / %03d" % [current, maximum]


func _on_ammo_changed(current: int, reserve: int, weapon_name: String) -> void:
	if ammo_label != null:
		ammo_label.text = "%s    %02d  /  %03d" % [weapon_name, current, reserve]


func _on_player_died() -> void:
	if title_label != null:
		title_label.text = "SPLATTED!  RESPAWNING..."
		get_tree().create_timer(1.6).timeout.connect(func(): title_label.text = "WORMING!")
