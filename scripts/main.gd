extends Node3D
## WORMING! A single-player worm FPS inside a large procedural cave world.

const TERRAIN = preload("res://scripts/terrain_generator.gd")
const PLAYER = preload("res://scripts/player.gd")
const WORLD_SEED := 20261224

var terrain
var player
var health_label: Label
var ammo_label: Label
var title_label: Label
var help_label: Label


func _ready() -> void:
	_setup_input()
	_setup_cavern_environment()
	_build_world()
	_spawn_player()
	_create_hud()
	# Center the desktop cursor before capture to avoid an initial X11 mouse-warp look jump.
	Input.warp_mouse(get_viewport().get_visible_rect().size * 0.5)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _process(_delta: float) -> void:
	if help_label != null and player != null:
		help_label.text = "WASD mover  •  SPACE pular  •  MOUSE atirar  •  RMB cavar  •  R recarregar  •  1/2/3 armas  •  V câmera  •  ESC mouse"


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
	_add_key_action("camera_toggle", KEY_V)
	_add_mouse_action("fire", MOUSE_BUTTON_LEFT)
	_add_mouse_action("dig", MOUSE_BUTTON_RIGHT)


func _add_key_action(action_name: String, keycode: Key) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	InputMap.action_add_event(action_name, event)


func _add_mouse_action(action_name: String, button: MouseButton) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
	var event := InputEventMouseButton.new()
	event.button_index = button
	InputMap.action_add_event(action_name, event)


func _setup_cavern_environment() -> void:
	var environment_node := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.035, 0.035, 0.04)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.76, 0.72, 0.65)
	environment.ambient_light_energy = 1.75
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.fog_enabled = true
	environment.fog_light_color = Color(0.12, 0.115, 0.105)
	environment.fog_density = 0.002
	environment_node.environment = environment
	add_child(environment_node)

	var cavern_light := OmniLight3D.new()
	cavern_light.name = "SoftCavernGlow"
	cavern_light.position = Vector3(0.0, -8.0, 0.0)
	cavern_light.light_color = Color(1.0, 0.76, 0.52)
	cavern_light.light_energy = 4.8
	cavern_light.omni_range = 48.0
	cavern_light.shadow_enabled = false
	add_child(cavern_light)

	var fill_light := OmniLight3D.new()
	fill_light.name = "CoolCavernFill"
	fill_light.position = Vector3(-10.0, -5.0, -10.0)
	fill_light.light_color = Color(0.42, 0.64, 0.78)
	fill_light.light_energy = 2.0
	fill_light.omni_range = 34.0
	add_child(fill_light)

	var warm_fill := OmniLight3D.new()
	warm_fill.name = "WarmCavernBounce"
	warm_fill.position = Vector3(10.0, -8.5, 8.0)
	warm_fill.light_color = Color(1.0, 0.61, 0.34)
	warm_fill.light_energy = 2.7
	warm_fill.omni_range = 26.0
	add_child(warm_fill)

	var ceiling_fill := OmniLight3D.new()
	ceiling_fill.name = "CeilingCavernBounce"
	ceiling_fill.position = Vector3(0.0, -3.5, 2.0)
	ceiling_fill.light_color = Color(0.62, 0.73, 0.82)
	ceiling_fill.light_energy = 1.8
	ceiling_fill.omni_range = 30.0
	add_child(ceiling_fill)

	var floor_fill := OmniLight3D.new()
	floor_fill.name = "FloorCavernBounce"
	floor_fill.position = Vector3(0.0, -14.2, 0.0)
	floor_fill.light_color = Color(1.0, 0.79, 0.58)
	floor_fill.light_energy = 4.5
	floor_fill.omni_range = 28.0
	add_child(floor_fill)


func _build_world() -> void:
	terrain = TERRAIN.new()
	terrain.name = "Large_3D_Noise_Cavern_Map"
	add_child(terrain)
	terrain.generate(WORLD_SEED)

	# Temporary marker to isolate camera visibility.
	var marker := MeshInstance3D.new()
	marker.name = "DEBUG_CAVE_VISIBILITY_MARKER"
	var marker_mesh := BoxMesh.new()
	marker_mesh.size = Vector3(2.4, 4.0, 1.2)
	marker.mesh = marker_mesh
	marker.position = Vector3(0.0, -13.7, -9.0)
	marker.layers = 1
	var marker_material := StandardMaterial3D.new()
	marker_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	marker_material.albedo_color = Color(1.0, 0.08, 0.04)
	marker.material_override = marker_material
	add_child(marker)


func _spawn_player() -> void:
	player = PLAYER.new()
	player.spawn_position = Vector3(0.0, -16.75, 0.0)
	player.position = player.spawn_position
	add_child(player)
	player.health_changed.connect(_on_health_changed)
	player.ammo_changed.connect(_on_ammo_changed)
	player.died.connect(_on_player_died)


func _create_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HUD"
	add_child(layer)

	title_label = Label.new()
	title_label.text = "WORMING!"
	title_label.position = Vector2(24.0, 18.0)
	title_label.add_theme_font_size_override("font_size", 31)
	title_label.add_theme_color_override("font_color", Color(0.86, 0.91, 0.58))
	layer.add_child(title_label)

	health_label = Label.new()
	health_label.position = Vector2(25.0, 650.0)
	health_label.add_theme_font_size_override("font_size", 24)
	health_label.add_theme_color_override("font_color", Color(0.58, 0.94, 0.48))
	layer.add_child(health_label)

	ammo_label = Label.new()
	ammo_label.position = Vector2(820.0, 638.0)
	ammo_label.size = Vector2(430.0, 55.0)
	ammo_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ammo_label.add_theme_font_size_override("font_size", 22)
	ammo_label.add_theme_color_override("font_color", Color(0.89, 0.74, 0.42))
	layer.add_child(ammo_label)

	help_label = Label.new()
	help_label.position = Vector2(260.0, 20.0)
	help_label.size = Vector2(990.0, 28.0)
	help_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	help_label.add_theme_font_size_override("font_size", 13)
	help_label.add_theme_color_override("font_color", Color(0.78, 0.76, 0.69))
	layer.add_child(help_label)

	var crosshair := Control.new()
	crosshair.name = "Crosshair"
	crosshair.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	layer.add_child(crosshair)
	for item in [
		[Vector2(-1.0, -10.0), Vector2(2.0, 7.0)],
		[Vector2(-1.0, 3.0), Vector2(2.0, 7.0)],
		[Vector2(-10.0, -1.0), Vector2(7.0, 2.0)],
		[Vector2(3.0, -1.0), Vector2(7.0, 2.0)]
	]:
		var mark := ColorRect.new()
		mark.position = item[0]
		mark.size = item[1]
		mark.color = Color(0.96, 0.94, 0.82, 0.95)
		crosshair.add_child(mark)

	_on_health_changed(100, 100)
	_on_ammo_changed(30, 150, "CAVE CARVER")


func _on_health_changed(current: int, maximum: int) -> void:
	if health_label != null:
		health_label.text = "♥  %03d / %03d" % [current, maximum]


func _on_ammo_changed(current: int, reserve: int, weapon_name: String) -> void:
	if ammo_label != null:
		ammo_label.text = "%s    %02d  /  %03d" % [weapon_name, current, reserve]


func _on_player_died() -> void:
	if title_label != null:
		title_label.text = "SPLATTED!  respawning..."
		get_tree().create_timer(1.3).timeout.connect(func(): title_label.text = "WORMING!")
