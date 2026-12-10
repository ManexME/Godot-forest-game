extends CharacterBody3D
@export var walk_speed := 3.2
@export var fast_speed := 5.2
@export var mouse_sensitivity := 0.0025
@export var gravity := 12.0

@export var bob_amplitude_x := 0.045   # cuánto se mueve la cámara a los lados
@export var bob_amplitude_y := 0.025   # cuánto sube/baja (sutil)
@export var bob_frequency := 9.0       # ciclos por unidad de velocidad

var camera: Camera3D
var pitch := 0.0
var controls_enabled := true
var movement_enabled := true  # independiente de controls_enabled: al sentarse, la cámara sigue libre pero no se puede caminar

# --- Campo de visión limitado al estar sentado ---
var sitting := false
var _sit_yaw_center := 0.0
@export var sit_yaw_limit := deg_to_rad(40.0)   # cuánto puede girar la cabeza a izq/dcha sentado
@export var sit_pitch_limit := deg_to_rad(25.0) # cuánto puede mirar arriba/abajo sentado
var footstep_player: AudioStreamPlayer
var footstep_sounds: Array[AudioStream] = []
var _footstep_index := 0
var _last_step_phase := 0
var camera_base_pos: Vector3
var bob_time := 0.0

# --- Depuración temporal ---
var _debug_timer := 0.0

func _ready() -> void:
	camera = get_node_or_null("Camera3D")
	if camera:
		camera_base_pos = camera.position
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

	footstep_sounds = [
		load("res://assets/audio/footstep/data_pion-st1-footstep-sfx-323053.ogg"),
		load("res://assets/audio/footstep/data_pion-st2-footstep-sfx-323055.ogg"),
	]
	footstep_player = AudioStreamPlayer.new()
	footstep_player.bus = "Master"
	footstep_player.volume_db = -30.0
	add_child(footstep_player)

	print("[Player debug] _ready | floor_max_angle=", rad_to_deg(floor_max_angle),
		" | global_position=", global_position)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and controls_enabled:
		if sitting:
			var new_yaw: float = rotation.y - event.relative.x * mouse_sensitivity
			rotation.y = clamp(new_yaw, _sit_yaw_center - sit_yaw_limit, _sit_yaw_center + sit_yaw_limit)
			pitch = clamp(pitch - event.relative.y * mouse_sensitivity, -sit_pitch_limit, sit_pitch_limit)
		else:
			rotate_y(-event.relative.x * mouse_sensitivity)
			pitch = clamp(pitch - event.relative.y * mouse_sensitivity, -1.52, 1.52)
		if camera:
			camera.rotation.x = pitch
	elif event.is_action_pressed("pause_menu"):
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

func set_sitting(value: bool) -> void:
	sitting = value
	if value:
		_sit_yaw_center = rotation.y

func _physics_process(delta: float) -> void:
	if not camera:
		camera = get_node_or_null("Camera3D")
		if camera:
			camera_base_pos = camera.position

	_debug_timer += delta
	if _debug_timer >= 0.5:
		_debug_timer = 0.0
		var floor_normal := get_floor_normal() if is_on_floor() else Vector3.ZERO
		print("[Player debug] movement_enabled=", movement_enabled,
			" | position=", global_position,
			" | velocity=", velocity,
			" | on_floor=", is_on_floor(),
			" | on_wall=", is_on_wall(),
			" | on_ceiling=", is_on_ceiling(),
			" | floor_normal=", floor_normal,
			" | get_slide_collision_count=", get_slide_collision_count())
		for i in range(get_slide_collision_count()):
			var col := get_slide_collision(i)
			print("    colision[", i, "] normal=", col.get_normal(),
				" | angle_deg=", rad_to_deg(col.get_angle()),
				" | collider=", col.get_collider().name if col.get_collider() else "null",
				" | collider_path=", col.get_collider().get_path() if col.get_collider() else "null")

	if not movement_enabled:
		velocity = Vector3.ZERO
		return

	var input_vec := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var direction := (transform.basis * Vector3(input_vec.x, 0, input_vec.y)).normalized()
	var speed := fast_speed if Input.is_action_pressed("sprint") else walk_speed
	if direction.length() > 0.01:
		velocity.x = direction.x * speed
		velocity.z = direction.z * speed
	else:
		velocity.x = move_toward(velocity.x, 0.0, speed * 8.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, speed * 8.0 * delta)
	if not is_on_floor():
		velocity.y -= gravity * delta
	else:
		velocity.y = -0.2
	move_and_slide()

	_apply_head_bob(delta)

func _apply_head_bob(delta: float) -> void:
	if not camera:
		return
	var horizontal_speed := Vector2(velocity.x, velocity.z).length()
	var is_walking := horizontal_speed > 0.15 and is_on_floor()
	if is_walking:
		bob_time += delta * bob_frequency * (horizontal_speed / walk_speed)
		var offset_x := sin(bob_time) * bob_amplitude_x
		var offset_y := absf(sin(bob_time)) * bob_amplitude_y
		camera.position.x = camera_base_pos.x + offset_x
		camera.position.y = camera_base_pos.y + offset_y

		# --- Sonido de pasos ---
		var current_phase := int(bob_time / PI)
		if current_phase != _last_step_phase:
			_last_step_phase = current_phase
			_play_footstep()
	else:
		bob_time = 0.0
		_last_step_phase = 0
		camera.position.x = lerp(camera.position.x, camera_base_pos.x, delta * 8.0)
		camera.position.y = lerp(camera.position.y, camera_base_pos.y, delta * 8.0)

func _play_footstep() -> void:
	if footstep_sounds.is_empty():
		return
	footstep_player.stream = footstep_sounds[_footstep_index]
	footstep_player.pitch_scale = randf_range(0.92, 1.08)  # variación natural
	footstep_player.play()
	_footstep_index = (_footstep_index + 1) % footstep_sounds.size()
