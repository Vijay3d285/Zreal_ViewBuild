extends Node3D

var _json_data: Dictionary = {}
var _status_label: Label = null
var _loading_canvas: CanvasLayer = null

func _ready() -> void:
	var input_path := ""

	# 1. Check for user args (after "--")
	var user_args := OS.get_cmdline_user_args()
	if not user_args.is_empty():
		input_path = user_args[0]
	
	# 2. Check for standard args (drag onto EXE)
	if input_path == "":
		for arg in OS.get_cmdline_args():
			if arg.ends_with(".glb") or arg.ends_with(".gltf") or arg.ends_with(".json"):
				input_path = arg
				break

	# 3. Check for default files next to the EXE
	if input_path == "":
		var exe_dir := OS.get_executable_path().get_base_dir()
		var default_json := exe_dir.path_join("room.json")
		var default_glb := exe_dir.path_join("room.glb")
		if FileAccess.file_exists(default_json):
			input_path = default_json
			print("Using default JSON: %s" % default_json)
		elif FileAccess.file_exists(default_glb):
			input_path = default_glb
			print("Using default GLB: %s" % default_glb)

	if input_path == "":
		push_warning("No input file found. Place 'room.json' or 'room.glb' next to the EXE.")
		return
	if not FileAccess.file_exists(input_path):
		push_error("File not found: %s" % input_path)
		return

	# Route based on file type
	if input_path.ends_with(".json"):
		print("Loading JSON: %s" % input_path)
		_load_from_json(input_path)
	else:
		_load_json_config(input_path)
		print("Loading GLB: %s" % input_path)
		_load_glb(input_path)


# ============================================================
# LOADING SCREEN
# ============================================================

func _show_loading(msg: String) -> void:
	if _loading_canvas == null:
		_loading_canvas = CanvasLayer.new()
		_loading_canvas.layer = 100
		add_child(_loading_canvas)

		var bg := ColorRect.new()
		bg.color = Color(0.08, 0.08, 0.10, 1.0)
		bg.set_anchors_preset(Control.PRESET_FULL_RECT)
		_loading_canvas.add_child(bg)

		_status_label = Label.new()
		_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_status_label.set_anchors_preset(Control.PRESET_FULL_RECT)
		_status_label.add_theme_font_size_override("font_size", 22)
		_status_label.add_theme_color_override("font_color", Color(0.9, 0.95, 1.0))
		_loading_canvas.add_child(_status_label)

	_status_label.text = msg


func _hide_loading() -> void:
	if _loading_canvas:
		_loading_canvas.queue_free()
		_loading_canvas = null
		_status_label = null


func _show_controls_overlay() -> void:
	var canvas := CanvasLayer.new()
	canvas.name = "ControlsOverlay"
	canvas.layer = 90
	add_child(canvas)

	# Semi-transparent background panel
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.0, 0.0, 0.0, 0.45)
	style.corner_radius_top_left = 10
	style.corner_radius_top_right = 10
	style.corner_radius_bottom_left = 10
	style.corner_radius_bottom_right = 10
	style.content_margin_left = 18
	style.content_margin_right = 18
	style.content_margin_top = 14
	style.content_margin_bottom = 14
	panel.add_theme_stylebox_override("panel", style)
	panel.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	panel.position = Vector2(-16, -16)  # offset from corner
	canvas.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	panel.add_child(vbox)

	# Title
	var title := Label.new()
	title.text = "Controls"
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", Color(1.0, 0.85, 0.4))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	vbox.add_child(title)

	# Separator
	var sep := HSeparator.new()
	sep.add_theme_constant_override("separation", 6)
	vbox.add_child(sep)

	# Key mappings
	var controls := [
		["W A S D", "Move"],
		["Mouse", "Look around"],
		["Left Click", "Grab / Drop furniture"],
		["Scroll", "Rotate grabbed"],
		["Right Click", "Cancel grab"],
		["Space", "Jump"],
		["V", "Toggle Spectator/Fly Mode"],
		["E / Q", "Fly Up / Down"],
		["Esc", "Release cursor / Quit"],
	]

	for entry in controls:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		vbox.add_child(row)

		var key_label := Label.new()
		key_label.text = entry[0]
		key_label.add_theme_font_size_override("font_size", 15)
		key_label.add_theme_color_override("font_color", Color(0.7, 0.9, 1.0))
		key_label.custom_minimum_size.x = 90
		row.add_child(key_label)

		var desc_label := Label.new()
		desc_label.text = entry[1]
		desc_label.add_theme_font_size_override("font_size", 15)
		desc_label.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
		row.add_child(desc_label)

	# Auto-fade after 8 seconds
	var tween := create_tween()
	tween.tween_interval(8.0)
	tween.tween_property(canvas, "modulate:a", 0.0, 2.0)
	tween.tween_callback(canvas.queue_free)


# ============================================================
# JSON INPUT PATH (auto-downloads assets, then builds scene)
# ============================================================

func _load_from_json(json_path: String) -> void:
	var file := FileAccess.open(json_path, FileAccess.READ)
	if file == null:
		push_error("Failed to open JSON: %s" % json_path)
		return
	var content := file.get_as_text()
	file.close()

	var json := JSON.new()
	if json.parse(content) != OK:
		push_error("JSON parse error: %s (line %d)" % [json.get_error_message(), json.get_error_line()])
		return

	_json_data = json.data
	_show_loading("Preparing assets...")

	# ── Step 1: Auto-download assets ──
	var downloader_script = load("res://AssetDownloader.gd")
	var downloader := Node.new()
	downloader.set_script(downloader_script)
	downloader.name = "AssetDownloader"
	add_child(downloader)

	# Connect status signals to update loading screen
	downloader.status_updated.connect(func(msg): _show_loading(msg))
	downloader.progress_updated.connect(func(cur, tot):
		_show_loading("Downloading assets... %d / %d" % [cur, tot])
	)

	# Determine cloud_assets directory (next to the EXE / next to the JSON)
	var asset_dir := json_path.get_base_dir().path_join("cloud_assets")
	var prepared_data: Dictionary = await downloader.prepare(_json_data, asset_dir)
	downloader.queue_free()

	# ── Step 2: Save localized JSON for future re-use ──
	var local_json_path := json_path.get_basename() + "_local.json"
	_save_localized_json(prepared_data, local_json_path)

	# ── Step 3: Build the scene ──
	_show_loading("Building room...")
	var builder_script = load("res://SceneBuilder.gd")
	var builder := Node3D.new()
	builder.set_script(builder_script)
	builder.name = "SceneBuilderRoot"
	add_child(builder)
	builder.call("build_scene", prepared_data)

	_show_loading("Finalizing geometry...")
	for i in range(10):
		await get_tree().process_frame

	# ── Step 4: Standard pipeline ──
	var aabb = _normalize_model(builder)
	_generate_collisions(builder)
	_cleanup_engine_lights()
	_setup_lighting()
	get_viewport().mesh_lod_threshold = 0.0

	await get_tree().process_frame
	await get_tree().physics_frame
	_position_player_in_model(builder, aabb)

	_hide_loading()
	_show_controls_overlay()
	_attach_asset_mover()
	print("Scene ready!")


func _save_localized_json(data: Dictionary, path: String) -> void:
	var json_str := JSON.stringify(data, "\t")
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file:
		file.store_string(json_str)
		file.close()
		print("Saved localized JSON: %s" % path)


# ============================================================
# GLB INPUT PATH (unchanged)
# ============================================================

func _load_json_config(glb_path: String) -> void:
	var json_path := glb_path.get_basename() + ".json"
	if not FileAccess.file_exists(json_path):
		if glb_path.get_file() == "room.glb":
			json_path = glb_path.get_base_dir().path_join("room.json")
	if FileAccess.file_exists(json_path):
		print("Loading JSON config: %s" % json_path)
		var file := FileAccess.open(json_path, FileAccess.READ)
		var content := file.get_as_text()
		var json = JSON.new()
		if json.parse(content) == OK:
			_json_data = json.data
			print("JSON config loaded.")
		else:
			push_error("Failed to parse JSON: %s (line %d)" % [json.get_error_message(), json.get_error_line()])


func _load_glb(path: String) -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file(path, state)
	if err != OK:
		push_error("Failed to load GLB: %s (error %d)" % [path, err])
		return
	var model: Node3D = doc.generate_scene(state)
	if model == null:
		push_error("generate_scene() returned null")
		return
	add_child(model)
	print("Model loaded.")

	var aabb = _normalize_model(model)
	_generate_collisions(model)
	_cleanup_engine_lights()
	_setup_lighting()
	get_viewport().mesh_lod_threshold = 0.0

	await get_tree().process_frame
	await get_tree().physics_frame
	_position_player_in_model(model, aabb)
	_show_controls_overlay()
	_attach_asset_mover()


# ============================================================
# ASSET MOVER (furniture drag system)
# ============================================================

func _attach_asset_mover() -> void:
	var player = get_node_or_null("Player")
	if player == null:
		push_warning("No Player node found, skipping AssetMover.")
		return
	
	var mover_script = load("res://AssetMover.gd")
	var mover := Node.new()
	mover.set_script(mover_script)
	mover.name = "AssetMover"
	player.add_child(mover)
	
	# Connect dragging signal to player's is_dragging flag
	mover.dragging_changed.connect(func(dragging):
		player.is_dragging = dragging
	)
	print("AssetMover attached to Player.")


# ============================================================
# SHARED PIPELINE
# ============================================================

func _normalize_model(model: Node3D) -> AABB:
	var meshes = model.find_children("*", "MeshInstance3D", true, false)
	var aabb := AABB()
	var found := false
	for mesh: MeshInstance3D in meshes:
		var global_aabb := mesh.global_transform * mesh.get_aabb()
		if not found:
			aabb = global_aabb
			found = true
		else:
			aabb = aabb.merge(global_aabb)
	if not found:
		push_warning("Normalize: No meshes found.")
		return aabb
	print("Original AABB: %s  Center: %s" % [aabb, aabb.get_center()])
	model.global_position -= aabb.get_center()
	model.scale = Vector3.ONE
	var final_aabb := AABB()
	found = false
	for mesh: MeshInstance3D in meshes:
		var local_aabb := mesh.transform * mesh.get_aabb()
		if not found:
			final_aabb = local_aabb
			found = true
		else:
			final_aabb = final_aabb.merge(local_aabb)
	print("Normalized AABB: %s" % final_aabb)
	return final_aabb


func _cleanup_engine_lights() -> void:
	for light_name in ["ZrealAutoLight", "ZrealAutoFillLight", "ZrealAutoEnvironment"]:
		var node = get_node_or_null(light_name)
		if node:
			print("Removing engine light: %s" % light_name)
			node.queue_free()
	for model_node in get_children():
		if model_node.name in ["Player", "WorldEnvironment", "DirectionalLight3D"]:
			continue
		for light_name in ["ZrealAutoLight", "ZrealAutoFillLight", "ZrealAutoEnvironment"]:
			var node = model_node.get_node_or_null(light_name)
			if node:
				node.queue_free()


func _setup_lighting() -> void:
	var env_node = get_node_or_null("WorldEnvironment")
	if env_node and env_node.environment:
		env_node.environment.ambient_light_energy = 0.2
		env_node.environment.ambient_light_color = Color(1.0, 0.98, 0.95)
	var sun = get_node_or_null("DirectionalLight3D")
	if sun:
		sun.light_energy = 0.3
		sun.rotation_degrees = Vector3(-45, 45, 0)
		sun.shadow_enabled = true
		sun.shadow_bias = -0.0001
	var player = get_node_or_null("Player")
	if player:
		_setup_player_smart_lights(player)


func _setup_player_smart_lights(player: Node3D) -> void:
	var cam = player.get_node_or_null("Camera3D")
	if not cam: return
	for child in player.get_children():
		if child.name.begins_with("SmartLight"):
			child.queue_free()
	var configs = [
		{"offset": Vector3(0, 2.5, 0), "energy": 0.8, "range": 15.0, "name": "Overhead"},
		{"offset": Vector3(0, 0.5, 2.5), "energy": 0.6, "range": 12.0, "name": "Front"},
		{"offset": Vector3(2.0, 0.5, 0), "energy": 0.4, "range": 10.0, "name": "Right"},
		{"offset": Vector3(-2.0, 0.5, 0), "energy": 0.4, "range": 10.0, "name": "Left"}
	]
	for c in configs:
		var light = OmniLight3D.new()
		light.name = "SmartLight_" + c["name"]
		light.position = c["offset"]
		light.light_energy = c["energy"]
		light.omni_range = c["range"]
		light.shadow_enabled = true
		light.light_color = Color(1.0, 0.98, 0.92)
		player.add_child(light)


func _generate_collisions(root: Node) -> void:
	var meshes = root.find_children("*", "MeshInstance3D", true, false)
	for mesh: MeshInstance3D in meshes:
		mesh.create_trimesh_collision()
	print("Generated collisions for %d meshes." % meshes.size())


func _position_player_in_model(_model: Node3D, aabb: AABB) -> void:
	var player := get_node_or_null("Player")
	if not player: return
	var spawn_pos := _get_smart_spawn_position(aabb)
	if spawn_pos != Vector3.ZERO:
		player.global_position = spawn_pos
		print("Player at: %s" % spawn_pos)
	else:
		player.global_position = Vector3(0, aabb.position.y + 1.5, 0)
		print("Player fallback: %s" % player.global_position)


func _get_smart_spawn_position(aabb: AABB) -> Vector3:
	var space_state := get_world_3d().direct_space_state
	var grid_size := 10
	var step_x := aabb.size.x / grid_size
	var step_z := aabb.size.z / grid_size
	var best_interior_pos := Vector3.ZERO
	var best_interior_score := -1.0
	var best_outdoor_pos := Vector3.ZERO
	var best_outdoor_score := -1.0
	var ultimate_fallback := Vector3.ZERO

	for i in range(grid_size):
		for j in range(grid_size):
			var x := aabb.position.x + (i * step_x) + (step_x * 0.5)
			var z := aabb.position.z + (j * step_z) + (step_z * 0.5)
			var current_y := aabb.position.y + aabb.size.y + 1.0
			for attempt in range(4):
				var from := Vector3(x, current_y, z)
				var to := Vector3(x, aabb.position.y - 10.0, z)
				var result := space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to))
				if result.is_empty(): break
				var hit_pos: Vector3 = result.position
				if ultimate_fallback == Vector3.ZERO:
					ultimate_fallback = hit_pos + Vector3(0, 1.1, 0)
				var ceil_query := PhysicsRayQueryParameters3D.create(hit_pos + Vector3(0, 0.2, 0), hit_pos + Vector3(0, 15.0, 0))
				var ceil_res := space_state.intersect_ray(ceil_query)
				var has_ceiling := not ceil_res.is_empty()
				var height = hit_pos.distance_to(ceil_res.position) if has_ceiling else 100.0
				var clearance := 0.0
				for dir in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
					var wq := PhysicsRayQueryParameters3D.create(hit_pos + Vector3(0, 1.0, 0), hit_pos + Vector3(0, 1.0, 0) + dir * 1.5)
					var wr := space_state.intersect_ray(wq)
					clearance += hit_pos.distance_to(wr.position) if not wr.is_empty() else 1.5
				var score = (clearance * 100.0) - (hit_pos.y - aabb.position.y) * 20.0
				if has_ceiling and height > 1.7:
					if score > best_interior_score:
						best_interior_score = score
						best_interior_pos = hit_pos + Vector3(0, 0.1, 0)
				elif height > 1.7:
					if score > best_outdoor_score:
						best_outdoor_score = score
						best_outdoor_pos = hit_pos + Vector3(0, 0.1, 0)
				current_y = hit_pos.y - 0.5

	if best_interior_pos != Vector3.ZERO: return best_interior_pos
	if best_outdoor_pos != Vector3.ZERO: return best_outdoor_pos
	return ultimate_fallback
