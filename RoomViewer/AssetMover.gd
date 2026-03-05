extends Node

# AssetMover.gd
# Click-and-drag furniture moving system for the RoomViewer walkthrough.
# Attach as a child of the Player node.
#
# Center crosshair shows what you're aiming at:
#   White = no target   |   Green = hovering over furniture
#   Blue = currently grabbed (object follows your gaze)
#
# Left-click on furniture → grab (object follows where you look)
# Mouse wheel while grabbed → rotate ±15°
# Right-click while grabbed → cancel (snap back)
# Left-click again → drop in new position

const GRAB_DISTANCE := 50.0       # Max raycast distance
const ROTATE_STEP := deg_to_rad(15.0)  # Per scroll tick
const CROSSHAIR_SIZE := 20        # Crosshair arm length in pixels
const CROSSHAIR_THICKNESS := 2    # Line thickness
const PLACE_DISTANCE := 5.0       # Distance in front of camera when placing on flat ground

var _camera: Camera3D = null
var _player: CharacterBody3D = null
var _grabbed: StaticBody3D = null
var _original_pos: Vector3 = Vector3.ZERO
var _original_rot: float = 0.0
var _grab_y: float = 0.0           # Y-height to constrain movement to
var _highlight_materials: Array = []  # Backup for restoring materials

# Crosshair UI
var _crosshair_canvas: CanvasLayer = null
var _crosshair: Control = null
var _hover_target: StaticBody3D = null  # What we're currently aiming at

signal dragging_changed(is_dragging: bool)


func _ready() -> void:
	_player = get_parent() as CharacterBody3D
	if _player:
		_camera = _player.get_node_or_null("Camera3D")
	if not _camera:
		push_warning("AssetMover: No Camera3D found on parent player node.")
		return
	_create_crosshair()


func _process(_delta: float) -> void:
	if not _camera: return

	# If we're holding something, move it every frame to follow the camera aim
	if _grabbed != null:
		_move_grabbed()
		_crosshair.queue_redraw()
	else:
		_update_hover()


func _create_crosshair() -> void:
	_crosshair_canvas = CanvasLayer.new()
	_crosshair_canvas.name = "CrosshairLayer"
	_crosshair_canvas.layer = 100
	add_child(_crosshair_canvas)

	_crosshair = Control.new()
	_crosshair.name = "Crosshair"
	_crosshair.set_anchors_preset(Control.PRESET_FULL_RECT)
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE  # Don't block mouse events
	_crosshair.connect("draw", _draw_crosshair)
	_crosshair_canvas.add_child(_crosshair)


func _draw_crosshair() -> void:
	if _crosshair == null: return
	var center := _crosshair.get_viewport_rect().size / 2.0
	var color := Color.WHITE
	var gap := 4  # Gap in center
	var arm := CROSSHAIR_SIZE

	if _grabbed != null:
		color = Color(0.3, 0.7, 1.0)  # Blue when grabbed
		gap = 6
		arm = 14
	elif _hover_target != null:
		color = Color(0.3, 1.0, 0.4)  # Green when hovering over furniture

	# Draw crosshair lines (4 arms with center gap)
	_crosshair.draw_line(Vector2(center.x, center.y - gap), Vector2(center.x, center.y - gap - arm), color, CROSSHAIR_THICKNESS)
	_crosshair.draw_line(Vector2(center.x, center.y + gap), Vector2(center.x, center.y + gap + arm), color, CROSSHAIR_THICKNESS)
	_crosshair.draw_line(Vector2(center.x - gap, center.y), Vector2(center.x - gap - arm, center.y), color, CROSSHAIR_THICKNESS)
	_crosshair.draw_line(Vector2(center.x + gap, center.y), Vector2(center.x + gap + arm, center.y), color, CROSSHAIR_THICKNESS)

	# Draw center dot when hovering or grabbed
	if _hover_target != null or _grabbed != null:
		_crosshair.draw_circle(center, 3, color)


func _update_hover() -> void:
	var prev_hover := _hover_target
	_hover_target = _cast_for_movable()
	if _hover_target != prev_hover:
		_crosshair.queue_redraw()


func _cast_for_movable() -> StaticBody3D:
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return null

	var space := _camera.get_world_3d().direct_space_state
	var from := _camera.global_position
	var to := from + (-_camera.global_transform.basis.z) * GRAB_DISTANCE

	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = 2  # Only hit movables (layer 2)
	var result := space.intersect_ray(query)

	if result.is_empty():
		return null

	var collider = result["collider"]
	if collider is StaticBody3D and collider.has_meta("movable"):
		return collider
	return null


func _unhandled_input(event: InputEvent) -> void:
	if not _camera: return

	# ── Left-click: Grab or Drop (toggle) ──
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if _grabbed == null:
			_try_grab()
		else:
			_drop()
		return

	# ── Right-click: Cancel grab ──
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		if _grabbed != null:
			_cancel()
		return

	# ── Mouse wheel: Rotate grabbed ──
	if _grabbed != null and event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			_grabbed.rotation.y += ROTATE_STEP
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			_grabbed.rotation.y -= ROTATE_STEP
			get_viewport().set_input_as_handled()


func _try_grab() -> void:
	if _hover_target == null:
		return

	_grabbed = _hover_target
	_original_pos = _grabbed.global_position
	_original_rot = _grabbed.rotation.y
	_grab_y = _grabbed.global_position.y

	_apply_highlight(true)
	_crosshair.queue_redraw()
	# NOTE: We do NOT disable mouse-look. The player keeps looking around
	# and the object follows the camera's aim point on the floor plane.
	print("Grabbed: ", _grabbed.name)


func _drop() -> void:
	if _grabbed == null: return
	print("Dropped: ", _grabbed.name, " at ", _grabbed.global_position)
	_apply_highlight(false)
	_grabbed = null
	_crosshair.queue_redraw()


func _cancel() -> void:
	if _grabbed == null: return
	print("Cancelled move for: ", _grabbed.name)
	_grabbed.global_position = _original_pos
	_grabbed.rotation.y = _original_rot
	_apply_highlight(false)
	_grabbed = null
	_crosshair.queue_redraw()


func _move_grabbed() -> void:
	if _grabbed == null or _camera == null: return

	var from := _camera.global_position
	var dir := -_camera.global_transform.basis.z

	# Try intersecting with horizontal plane at _grab_y
	if abs(dir.y) > 0.001:
		var t := (_grab_y - from.y) / dir.y
		if t > 0.5 and t < GRAB_DISTANCE:
			var hit_point := from + dir * t
			_grabbed.global_position = Vector3(hit_point.x, _grab_y, hit_point.z)
			return

	# Fallback: place at a fixed distance in front of camera at grab height
	var forward_flat := Vector3(dir.x, 0, dir.z).normalized()
	if forward_flat.length() > 0.1:
		var target := from + forward_flat * PLACE_DISTANCE
		_grabbed.global_position = Vector3(target.x, _grab_y, target.z)


func _apply_highlight(on: bool) -> void:
	if _grabbed == null and on: return

	var target = _grabbed if on else null
	if not on and _highlight_materials.size() == 0: return

	if on:
		_highlight_materials.clear()
		var meshes := _get_all_meshes(_grabbed)
		for mesh_inst in meshes:
			if not mesh_inst.mesh: continue
			for i in range(mesh_inst.mesh.get_surface_count()):
				var mat = mesh_inst.get_active_material(i)
				if mat and mat is StandardMaterial3D:
					_highlight_materials.append({"mesh": mesh_inst, "surface": i, "mat": mat})
					var hi_mat = mat.duplicate()
					hi_mat.emission_enabled = true
					hi_mat.emission = Color(0.3, 0.6, 1.0)
					hi_mat.emission_energy_multiplier = 0.4
					mesh_inst.set_surface_override_material(i, hi_mat)
	else:
		for entry in _highlight_materials:
			entry.mesh.set_surface_override_material(entry.surface, entry.mat)
		_highlight_materials.clear()


func _get_all_meshes(node: Node) -> Array:
	var meshes = []
	if node is MeshInstance3D:
		meshes.append(node)
	for child in node.get_children():
		meshes.append_array(_get_all_meshes(child))
	return meshes
