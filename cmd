# ============================================================
# RoomViewer Commands Reference
# ============================================================

# === BUILDING THE ENGINE ===

# 1. Navigate to your engine folder
cd d:\godot_view\engine

# 2. Build the Editor binary
python -m SCons platform=windows target=editor module_mono_enabled=yes

# 3. Generate Mono Glue (REQUIRED if you changed any C++ headers/APIs)
.\bin\godot.windows.editor.x86_64.mono.exe --headless --generate-mono-glue modules/mono/glue

# 4. Build the Release Template binary (This is what makes your EXE fast)
python -m SCons platform=windows target=template_release module_mono_enabled=yes


# === EXPORTING ROOMVIEWER.EXE ===

d:\godot_view\engine\bin\godot.windows.editor.x86_64.mono.exe --headless --path d:\godot_view\RoomViewer --export-release "Windows Desktop" d:\godot_view\RoomViewer\export\RoomViewer.exe 2>&1 | Select-String "(completed|Error)" | Select-Object -Last 3 -ExpandProperty Line

# Apply custom icon
d:\godot_view\rcedit\rcedit-x64.exe "d:\godot_view\RoomViewer\export\RoomViewer.exe" --set-icon "d:\godot_view\RoomViewer\icon.ico"; if ($LASTEXITCODE -eq 0) { "SUCCESS: Icon applied!" } else { "FAILED with code $LASTEXITCODE" }

# Clear icon cache
Stop-Process -Name explorer -Force; Start-Sleep 2; Start-Process explorer; Write-Host "Explorer restarted."


# === RUNNING ROOMVIEWER ===

# --- Option A: GLB file (existing workflow) ---
d:\godot_view\RoomViewer\export\RoomViewer.exe -- D:\godot_view\glb_files\test.glb

# --- Option B: JSON file (NEW - auto-downloads assets!) ---
# Just place room.json + .env next to RoomViewer.exe, then double-click!
# Or via command line:
d:\godot_view\RoomViewer\export\RoomViewer.exe -- d:\godot_view\json_files\sample5.json

# The EXE will automatically:
# 1. Fetch the asset database from the API
# 2. Download all GLB models + textures to cloud_assets/ folder
# 3. Save a localized JSON (sample5_local.json) for faster re-use
# 4. Build and display the room

# --- What to share with a user ---
# 1. RoomViewer.exe
# 2. room.json (rename your JSON to room.json)
# 3. .env (contains AZURE_SAS_TOKEN for downloading assets)
# That's it! User double-clicks the EXE and it handles everything.


# === OPTIONAL: Pre-download assets (Python, for faster loading) ===

python d:\godot_view\prepare_json.py d:\godot_view\json_files\sample5.json d:\godot_view\json_files\sample5_local.json
