extends CharacterBody3D

## First-person player controller.
## WASD to move, mouse to look, Space to jump, Escape to release cursor.

const SPEED := 5.0
const SPECTATOR_SPEED := 12.0
const JUMP_VELOCITY := 4.5
const MOUSE_SENSITIVITY := 0.002

@onready var camera: Camera3D = $Camera3D
@onready var collision_shape: CollisionShape3D = $CollisionShape3D

var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var is_spectator := false
var is_dragging := false  # Set by AssetMover when grabbing furniture

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	camera.fov = 60.0 # From JSON


func _unhandled_input(event: InputEvent) -> void:
	# ── Toggle mouse capture / Quit with Escape ──
	if event.is_action_pressed("ui_cancel"):
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		else:
			get_tree().quit()

	# ── Toggle Spectator (Noclip) Mode ──
	if event.is_action_pressed("toggle_noclip") or (event is InputEventKey and event.keycode == KEY_V and event.pressed):
		is_spectator = !is_spectator
		if is_spectator:
			print("Spectator Mode: ON (Noclip)")
			process_mode = PROCESS_MODE_ALWAYS
			# Disable collisions (mask 0)
			collision_mask = 0
		else:
			print("Spectator Mode: OFF")
			# Restore collisions (mask 1)
			collision_mask = 1
		
	# ── Mouse look (disabled while dragging furniture) ──
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and not is_dragging:
		rotate_y(-event.relative.x * MOUSE_SENSITIVITY)
		camera.rotate_x(-event.relative.y * MOUSE_SENSITIVITY)
		camera.rotation.x = clamp(camera.rotation.x, deg_to_rad(-70), deg_to_rad(70))


func _physics_process(delta: float) -> void:
	var move_speed = SPECTATOR_SPEED if is_spectator else SPEED
	
	# ── 1. Calculate Horizontal Movement (Decoupled from Floor) ──
	var input_dir := Vector2.ZERO
	if is_spectator:
		# Keyboard fallback for noclip reliability
		if Input.is_key_pressed(KEY_W): input_dir.y -= 1.0
		if Input.is_key_pressed(KEY_S): input_dir.y += 1.0
		if Input.is_key_pressed(KEY_A): input_dir.x -= 1.0
		if Input.is_key_pressed(KEY_D): input_dir.x += 1.0
	
	if input_dir == Vector2.ZERO:
		input_dir = Input.get_vector("left", "right", "forward", "back")

	# ── 2. Apply Movement Based on Mode ──
	if is_spectator:
		# Spectator Movement (Direct Flight / Noclip)
		var vertical_dir := 0.0
		if Input.is_key_pressed(KEY_E) or Input.is_key_pressed(KEY_SPACE): vertical_dir = 1.0
		if Input.is_key_pressed(KEY_Q): vertical_dir = -1.0
		
		var direction := (camera.global_transform.basis * Vector3(input_dir.x, vertical_dir, input_dir.y)).normalized()
		velocity = direction * move_speed
		global_position += velocity * delta # Direct position update
	else:
		# Normal Movement (Physics-based)
		var direction := (global_transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
		
		# Gravity
		if not is_on_floor():
			velocity.y -= gravity * delta

		# Jump
		if Input.is_action_just_pressed("jump") and is_on_floor():
			velocity.y = JUMP_VELOCITY

		if direction != Vector3.ZERO:
			velocity.x = direction.x * move_speed
			velocity.z = direction.z * move_speed
		else:
			velocity.x = move_toward(velocity.x, 0, move_speed)
			velocity.z = move_toward(velocity.z, 0, move_speed)

		move_and_slide()
