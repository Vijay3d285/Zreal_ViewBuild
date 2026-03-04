extends Node

# AssetDownloader.gd
# Downloads remote assets (GLBs, textures) referenced in a floor-plan JSON.
# Rewrites all paths to local cloud_assets/ directory. Replaces prepare_json.py.

const BASE_URL := "https://zrealtystoragedev.blob.core.windows.net/"
const ASSET_API_KEY := "zrsk_dev_41fbb72c9a0e5f1c8d2a9b6d4e8f3c2"
const ASSET_API_HEADER := "ZRealtyServiceApiKey"
const ASSET_ENDPOINT := "http://216.48.182.24:4050/api/v1/AssetMaster/GetAllAssets3D"
const TEXTURE_ENDPOINT := "http://216.48.182.24:4050/api/v1/TextureMaster/GetAllTextureLibraries"
const MAX_CONCURRENT := 5

var _asset_id_to_hp: Dictionary = {}
var _lp_to_hp: Dictionary = {}
var _texture_filename_to_url: Dictionary = {}
var _download_dir: String = ""
var _sas_token: String = "sv=2024-11-04&ss=bfqt&srt=sco&sp=rwdlacupiytfx&se=2026-11-18T20:34:53Z&st=2025-09-12T12:19:53Z&spr=https,http&sig=KNQs7rhe81AeQfnd%2BS4QMPWWo55VbNICTufFVYe5KhA%3D"

signal status_updated(message: String)
signal progress_updated(completed: int, total: int)


## Main entry point. Returns a Dictionary with all paths rewritten to local.
func prepare(data: Dictionary, asset_dir: String) -> Dictionary:
	_download_dir = asset_dir
	DirAccess.make_dir_recursive_absolute(_download_dir)

	# Step 1: Fetch master data from API
	status_updated.emit("Fetching asset database...")
	await _fetch_master_data()

	# Step 2: Handle floor_plan_data if it's a JSON string
	if data.has("floor_plan_data") and typeof(data["floor_plan_data"]) == TYPE_STRING:
		var json := JSON.new()
		if json.parse(data["floor_plan_data"]) == OK:
			data["floor_plan_data"] = json.data

	# Step 3: Walk tree, collect downloads, rewrite paths
	status_updated.emit("Resolving asset URLs...")
	var download_queue: Array = []
	var processed = _process_node(data, download_queue)

	# Step 4: Deduplicate
	var unique: Dictionary = {}
	for entry in download_queue:
		if not unique.has(entry.url):
			unique[entry.url] = entry.local_path

	# Step 5: Download all
	var total := unique.size()
	if total > 0:
		status_updated.emit("Downloading %d assets..." % total)
		progress_updated.emit(0, total)
		await _download_all(unique)
	else:
		status_updated.emit("All assets already available.")

	return processed





# ── Master Data API ──────────────────────────────────────────

func _fetch_master_data() -> void:
	# 1. GLB Assets
	print("Fetching asset master data...")
	var asset_data = await _http_get_json(ASSET_ENDPOINT)
	if asset_data is Array:
		for item in asset_data:
			var hp_url = item.get("highPoly_Glb")
			if hp_url == null or not hp_url is String or hp_url.strip_edges() == "":
				continue
			var norm_hp: String = hp_url.strip_edges().replace("\\", "/")
			if norm_hp.begins_with("/"): norm_hp = norm_hp.substr(1)

			var aid = item.get("asset3D_Id")
			if aid != null:
				_asset_id_to_hp[int(aid)] = norm_hp

			for kf in ["lowPoly_Glb", "mediumPoly_Glb", "highPoly_Glb"]:
				var k = item.get(kf)
				if k != null and k is String and k.strip_edges() != "":
					var nk: String = k.strip_edges().replace("\\", "/")
					if nk.begins_with("/"): nk = nk.substr(1)
					_lp_to_hp[nk] = norm_hp
					_lp_to_hp[nk.get_file()] = norm_hp
		print("  Assets: %d ID maps, %d URL maps" % [_asset_id_to_hp.size(), _lp_to_hp.size()])
	else:
		print("  WARNING: Could not fetch asset master data")

	# 2. Textures
	print("Fetching texture master data...")
	var tex_data = await _http_get_json(TEXTURE_ENDPOINT)
	if tex_data is Array:
		for item in tex_data:
			for url_key in ["high_Resolution_Url", "low_Resolution_Url"]:
				var urls = item.get(url_key)
				if urls != null and urls is Array:
					for u in urls:
						if u is String and u.strip_edges() != "":
							var norm: String = u.strip_edges().replace("\\", "/")
							if not _texture_filename_to_url.has(norm.get_file()):
								_texture_filename_to_url[norm.get_file()] = norm
		print("  Textures: %d filename maps" % _texture_filename_to_url.size())
	else:
		print("  WARNING: Could not fetch texture master data")


func _http_get_json(url: String) -> Variant:
	var http := HTTPRequest.new()
	add_child(http)
	var headers := [ASSET_API_HEADER + ": " + ASSET_API_KEY, "Content-Type: application/json"]
	var err := http.request(url, headers)
	if err != OK:
		http.queue_free()
		return null
	var result = await http.request_completed
	http.queue_free()
	if result[0] != HTTPRequest.RESULT_SUCCESS or result[1] != 200:
		return null
	var json := JSON.new()
	if json.parse(result[3].get_string_from_utf8()) == OK:
		return json.data
	return null


# ── JSON Tree Processing ─────────────────────────────────────

func _process_node(node: Variant, queue: Array) -> Variant:
	if typeof(node) == TYPE_DICTIONARY:
		var d: Dictionary = node
		var new_dict := {}
		var asset_id = d.get("assetId_3D")
		var hp_override: Variant = null
		if asset_id != null:
			hp_override = _asset_id_to_hp.get(int(asset_id))
		for k in d:
			var v = d[k]
			if k == "SVG_URL":
				new_dict[k] = v
			elif typeof(v) == TYPE_STRING:
				new_dict[k] = _process_string(k, v, hp_override, asset_id, queue)
			else:
				new_dict[k] = _process_node(v, queue)
		return new_dict

	elif typeof(node) == TYPE_ARRAY:
		var arr: Array = node
		var new_arr := []
		for item in arr:
			new_arr.append(_process_node(item, queue))
		return new_arr

	return node


func _process_string(key: String, value: String, hp_override: Variant, asset_id: Variant, queue: Array) -> Variant:
	var resolved := value

	# 1. HP override for GLB fields
	if key in ["GLB_File_URL", "glb_Url"] and hp_override != null:
		resolved = str(hp_override)
	elif _has_3d_ext(value):
		var hp := _resolve_to_hp(value)
		if hp != value:
			resolved = hp

	# 2. Try to make a downloadable Azure URL
	var full_url := _get_full_url(resolved)
	if full_url != "" and _has_asset_ext(full_url):
		var filename := _clean_filename(full_url)
		var local_path := _download_dir.path_join(filename)
		queue.append({"url": full_url, "local_path": local_path})
		return local_path

	# 3. For texture keys: resolve missing local files via texture API
	if key in ["mapUrl", "normalUrl", "roughnessUrl", "aoUrl", "displacementUrl", "metalnessUrl", "emissionUrl"]:
		if value != "" and value != "null" and not FileAccess.file_exists(value):
			var fname := value.get_file()
			# Check cloud_assets cache first
			var cached := _download_dir.path_join(fname)
			if FileAccess.file_exists(cached):
				return cached
			# Look up in texture API
			if _texture_filename_to_url.has(fname):
				var azure_path: String = _texture_filename_to_url[fname]
				var dl_url := BASE_URL + azure_path
				queue.append({"url": dl_url, "local_path": cached})
				return cached

	return resolved


func _resolve_to_hp(url_str: String) -> String:
	var norm: String = url_str.strip_edges().replace("\\", "/")
	if norm.begins_with("/"): norm = norm.substr(1)
	if _lp_to_hp.has(norm): return _lp_to_hp[norm]
	if _lp_to_hp.has(norm.get_file()): return _lp_to_hp[norm.get_file()]
	return url_str


func _get_full_url(s: String) -> String:
	if s.begins_with("https://") or s.begins_with("http://"): return s
	if s.begins_with("glb-assets/"): return BASE_URL + s
	if s.begins_with("/glb-assets/"): return BASE_URL + s.substr(1)
	if s.begins_with("textures/"): return BASE_URL + s
	if s.begins_with("/textures/"): return BASE_URL + s.substr(1)
	return ""


func _has_3d_ext(s: String) -> bool:
	var l := s.to_lower()
	return l.ends_with(".glb") or l.ends_with(".gltf") or l.ends_with(".obj")


func _has_asset_ext(s: String) -> bool:
	var l := s.to_lower()
	for ext in [".glb", ".gltf", ".obj", ".png", ".jpg", ".jpeg"]:
		if ext in l: return true
	return false


func _clean_filename(url: String) -> String:
	var fname := url.get_file()
	if "?" in fname: fname = fname.substr(0, fname.find("?"))
	return fname.uri_decode()


# ── Parallel Download Engine ─────────────────────────────────

func _download_all(urls_to_paths: Dictionary) -> void:
	var entries := []
	for url in urls_to_paths:
		entries.append({"url": url, "local": urls_to_paths[url]})

	# IMPORTANT: Use a Dictionary for state so lambdas capture by reference.
	# GDScript lambdas capture local ints/floats by VALUE (copy), so
	# incrementing them inside a callback would modify a copy, not the original.
	# Dictionaries are reference types, so all callbacks share the same object.
	var state := {"active": 0, "completed": 0, "total": entries.size(), "idx": 0}

	while state.idx < state.total or state.active > 0:
		while state.active < MAX_CONCURRENT and state.idx < state.total:
			var entry = entries[state.idx]
			state.idx += 1
			# Skip cached
			if FileAccess.file_exists(entry.local):
				var f := FileAccess.open(entry.local, FileAccess.READ)
				if f and f.get_length() > 0:
					f.close()
					state.completed += 1
					progress_updated.emit(state.completed, state.total)
					print("  [CACHED] %s" % entry.local.get_file())
					continue
				if f: f.close()

			state.active += 1
			_start_download(entry.url, entry.local, func():
				state.active -= 1
				state.completed += 1
				progress_updated.emit(state.completed, state.total)
				status_updated.emit("Downloading assets... %d / %d" % [state.completed, state.total])
			)
		await get_tree().process_frame

	print("All %d downloads complete." % state.total)


func _start_download(url: String, local_path: String, on_done: Callable) -> void:
	var http := HTTPRequest.new()
	http.download_file = local_path
	add_child(http)

	var dl_url := url
	if _sas_token != "" and BASE_URL in url:
		var sep := "&" if "?" in url else "?"
		dl_url = url + sep + _sas_token

	http.request_completed.connect(func(rc, code, _h, _b):
		if rc == HTTPRequest.RESULT_SUCCESS and code >= 200 and code < 300:
			print("  [OK] %s" % local_path.get_file())
		else:
			print("  [FAIL] %s (result=%d, http=%d)" % [url.get_file(), rc, code])
			if FileAccess.file_exists(local_path):
				DirAccess.remove_absolute(local_path)
		http.queue_free()
		on_done.call()
	)

	var err := http.request(dl_url, ["User-Agent: Mozilla/5.0"])
	if err != OK:
		print("  [FAIL] Request error %d for %s" % [err, url.get_file()])
		http.queue_free()
		on_done.call()
