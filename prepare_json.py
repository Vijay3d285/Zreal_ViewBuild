"""
prepare_json.py
Downloads remote assets (GLBs, textures) referenced in a floor-plan JSON file
and rewrites URLs to local paths. Produces a 'localized' JSON that RoomViewer.exe
can consume directly.

Usage:
    python prepare_json.py <input.json> <output_local.json>

Example:
    python prepare_json.py json_files/sample5.json json_files/sample5_local.json
    RoomViewer.exe -- json_files/sample5_local.json
"""

import os
import sys
import json
from concurrent.futures import ThreadPoolExecutor
import urllib.request
import urllib.parse
from urllib.error import URLError

# Configuration
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
ASSETS_DIR = os.path.join(SCRIPT_DIR, "cloud_assets")
os.makedirs(ASSETS_DIR, exist_ok=True)

BASE_URL = "https://zrealtystoragedev.blob.core.windows.net/"

# --- Load SAS Token from .env ---
def _load_sas_token():
    """Load SAS token from .env file."""
    env_paths = [
        os.path.join(SCRIPT_DIR, ".env"),
        os.path.join(os.path.dirname(SCRIPT_DIR), "zreal_engine_test", ".env"),
    ]
    for env_path in env_paths:
        if os.path.exists(env_path):
            with open(env_path, 'r', encoding='utf-8') as f:
                for line in f:
                    line = line.strip()
                    if line.startswith("AZURE_SAS_TOKEN="):
                        token = line.split("=", 1)[1].strip()
                        print(f"Loaded SAS token from: {env_path}")
                        return token
    print("WARNING: No AZURE_SAS_TOKEN found in any .env file!")
    return ""

SAS_TOKEN = _load_sas_token()

# --- Asset Master Data API (for High-Poly URL resolution) ---
ASSET_API_KEY = "zrsk_dev_41fbb72c9a0e5f1c8d2a9b6d4e8f3c2"
ASSET_API_HEADER = "ZRealtyServiceApiKey"
ASSET_ENDPOINT = "http://216.48.182.24:4050/api/v1/AssetMaster/GetAllAssets3D"
TEXTURE_ENDPOINT = "http://216.48.182.24:4050/api/v1/TextureMaster/GetAllTextureLibraries"

# Cache maps
_LP_TO_HP_MAP = {}
_ASSET_ID_TO_HP_MAP = {}
_TEXTURE_LR_TO_HR_MAP = {}

def _fetch_master_data():
    """Fetch asset master data from API and build LP->HP URL maps."""
    global _LP_TO_HP_MAP, _ASSET_ID_TO_HP_MAP, _TEXTURE_LR_TO_HR_MAP
    
    headers = {
        ASSET_API_HEADER: ASSET_API_KEY,
        "Content-Type": "application/json"
    }
    
    # 1. Fetch Assets (for GLB HP resolution)
    print("\n--- Fetching Asset Master Data from API ---")
    try:
        req = urllib.request.Request(ASSET_ENDPOINT, headers=headers)
        with urllib.request.urlopen(req, timeout=60) as resp:
            assets_list = json.loads(resp.read().decode('utf-8'))
        
        if isinstance(assets_list, list):
            for item in assets_list:
                hp_url = item.get('highPoly_Glb')
                if not hp_url or not isinstance(hp_url, str) or not hp_url.strip():
                    continue
                
                norm_hp = hp_url.strip().replace("\\", "/")
                if norm_hp.startswith("/"): norm_hp = norm_hp[1:]
                
                asset_id = item.get('asset3D_Id')
                if asset_id is not None:
                    _ASSET_ID_TO_HP_MAP[int(asset_id)] = norm_hp
                
                for key_field in ['lowPoly_Glb', 'mediumPoly_Glb', 'highPoly_Glb']:
                    k = item.get(key_field)
                    if k and isinstance(k, str) and k.strip():
                        norm_k = k.strip().replace("\\", "/")
                        if norm_k.startswith("/"): norm_k = norm_k[1:]
                        _LP_TO_HP_MAP[norm_k] = norm_hp
                        _LP_TO_HP_MAP[os.path.basename(norm_k)] = norm_hp
                        if not norm_k.startswith("http"):
                            _LP_TO_HP_MAP[BASE_URL + norm_k] = norm_hp
            
            print(f"  [OK] Loaded {len(assets_list)} assets, indexed {len(_LP_TO_HP_MAP)} URL mappings, {len(_ASSET_ID_TO_HP_MAP)} ID mappings")
        else:
            print("  [WARNING] Asset API response was not a list")
    except Exception as e:
        print(f"  [WARNING] Could not fetch asset master data: {e}")
        print("  Falling back to URLs as-is from JSON (will use low-poly)")
    
    # 2. Fetch Textures (for HR resolution)
    print("--- Fetching Texture Master Data from API ---")
    try:
        req = urllib.request.Request(TEXTURE_ENDPOINT, headers=headers)
        with urllib.request.urlopen(req, timeout=60) as resp:
            textures_list = json.loads(resp.read().decode('utf-8'))
        
        if isinstance(textures_list, list):
            for item in textures_list:
                hr_urls = item.get('high_Resolution_Url')
                lr_urls = item.get('low_Resolution_Url')
                
                if hr_urls and isinstance(hr_urls, list):
                    all_sources = []
                    if lr_urls and isinstance(lr_urls, list): 
                        all_sources.extend(lr_urls)
                    all_sources.extend(hr_urls)
                    
                    for s in all_sources:
                        if s and isinstance(s, str):
                            _TEXTURE_LR_TO_HR_MAP[s.strip().replace("\\", "/")] = hr_urls
            
            print(f"  [OK] Loaded {len(textures_list)} textures, indexed {len(_TEXTURE_LR_TO_HR_MAP)} URL mappings")
        else:
            print("  [WARNING] Texture API response was not a list")
    except Exception as e:
        print(f"  [WARNING] Could not fetch texture master data: {e}")


def _resolve_to_hp(url_str):
    """Given an asset URL/path, return its high-poly equivalent if available."""
    if not url_str or not isinstance(url_str, str):
        return url_str
    
    norm = url_str.strip().replace("\\", "/")
    if norm.startswith("/"): norm = norm[1:]
    
    hp = _LP_TO_HP_MAP.get(norm)
    if hp: return hp
    
    hp = _LP_TO_HP_MAP.get(os.path.basename(norm))
    if hp: return hp
    
    if not norm.startswith("http"):
        hp = _LP_TO_HP_MAP.get(BASE_URL + norm)
        if hp: return hp
    
    return url_str


def get_full_url(url_str):
    if not isinstance(url_str, str): return None
    if url_str.startswith("https://") or url_str.startswith("http://"):
        return url_str
    if url_str.startswith("glb-assets/"):
        return BASE_URL + url_str
    if url_str.startswith("/glb-assets/"):
        return BASE_URL + url_str[1:]
    if url_str.startswith("textures/"):
        return BASE_URL + url_str
    if url_str.startswith("/textures/"):
        return BASE_URL + url_str[1:]
    return None


def download_file(url, local_path):
    if os.path.exists(local_path) and os.path.getsize(local_path) > 0:
        print(f"  [CACHED] {os.path.basename(local_path)}")
        return local_path
        
    try:
        download_url = url
        if SAS_TOKEN and BASE_URL in url:
            separator = "&" if "?" in url else "?"
            download_url = f"{url}{separator}{SAS_TOKEN}"
        
        print(f"  [DOWNLOADING] {os.path.basename(urllib.parse.urlparse(url).path)}")
        req = urllib.request.Request(download_url, headers={'User-Agent': 'Mozilla/5.0'})
        with urllib.request.urlopen(req, timeout=60) as response, open(local_path, 'wb') as out_file:
            data = response.read()
            out_file.write(data)
        size_kb = os.path.getsize(local_path) / 1024
        print(f"  [OK] Downloaded: {os.path.basename(local_path)} ({size_kb:.1f} KB)")
        
        if local_path.lower().endswith('.glb'):
            try:
                with open(local_path, 'rb') as f:
                    head = f.read(8192)
                    if b"KHR_draco_mesh_compression" in head:
                        print(f"  [!! WARNING !!] {os.path.basename(local_path)} uses Draco compression!")
            except: pass
            
        return local_path
    except Exception as e:
        print(f"  [FAIL] {os.path.basename(urllib.parse.urlparse(url).path)} - {e}")
        if os.path.exists(local_path):
            try: os.remove(local_path)
            except: pass
        return None


def process_node(node, download_executor, downloaded_map):
    """Recursively traverse and replace URLs with local paths."""
    if isinstance(node, dict):
        new_dict = {}
        
        asset_id = node.get("assetId_3D")
        hp_override = None
        if asset_id is not None:
            hp_override = _ASSET_ID_TO_HP_MAP.get(int(asset_id))
        
        for k, v in node.items():
            if k == "SVG_URL": 
                new_dict[k] = v
                continue
                
            if isinstance(v, str):
                resolved_v = v
                
                if k in ("GLB_File_URL", "glb_Url") and hp_override:
                    print(f"  [HP-ID] {os.path.basename(v)} -> {os.path.basename(hp_override)} (assetId={asset_id})")
                    resolved_v = hp_override
                elif any(ext in v.lower() for ext in ['.glb', '.gltf', '.obj']):
                    hp_v = _resolve_to_hp(v)
                    if hp_v != v:
                        print(f"  [HP] {os.path.basename(v)} -> {os.path.basename(hp_v)}")
                        resolved_v = hp_v
                
                full_url = get_full_url(resolved_v)
                if full_url and any(ext in full_url.lower() for ext in ['.glb', '.gltf', '.obj', '.png', '.jpg', '.jpeg']):
                    filename = os.path.basename(urllib.parse.urlparse(full_url).path)
                    local_path = os.path.join(ASSETS_DIR, filename)

                    if full_url not in downloaded_map:
                        downloaded_map[full_url] = download_executor.submit(download_file, full_url, local_path)
                    
                    new_dict[k] = local_path.replace("\\", "/")
                else:
                    new_dict[k] = process_node(v, download_executor, downloaded_map)
            else:
                new_dict[k] = process_node(v, download_executor, downloaded_map)
        return new_dict
        
    elif isinstance(node, list):
        return [process_node(item, download_executor, downloaded_map) for item in node]
        
    else:
        return node


def main(input_json_path, output_json_path):
    print(f"Loading input JSON: {input_json_path}")
    with open(input_json_path, 'r', encoding='utf-8') as f:
        data = json.load(f)

    # Convert floor_plan_data to dict if it's a string
    is_string_floor_plan = False
    if "floor_plan_data" in data and isinstance(data["floor_plan_data"], str):
        is_string_floor_plan = True
        try:
            data["floor_plan_data"] = json.loads(data["floor_plan_data"])
        except json.JSONDecodeError as e:
            print(f"Failed to parse floor_plan_data string: {e}")
            sys.exit(1)

    # Traverse and fetch assets
    downloaded_map = {}
    with ThreadPoolExecutor(max_workers=10) as executor:
        print("Processing JSON and dispatching downloads...")
        data = process_node(data, executor, downloaded_map)

        print(f"Waiting for {len(downloaded_map)} downloads to complete...")
        for url, future in downloaded_map.items():
            res = future.result()
            if not res:
                print(f"WARNING: Missing asset for {url}")

    # Re-encode floor_plan_data if it started as a string
    if is_string_floor_plan:
        data["floor_plan_data"] = json.dumps(data["floor_plan_data"], ensure_ascii=False)

    print(f"Saving localized JSON to: {output_json_path}")
    with open(output_json_path, 'w', encoding='utf-8') as f:
        json.dump(data, f, indent=4, ensure_ascii=False)
        
    print("Done! The JSON is now localized.")
    print(f"\nNext step: Run RoomViewer with this JSON:")
    print(f"  RoomViewer.exe -- {os.path.abspath(output_json_path)}")


if __name__ == "__main__":
    if len(sys.argv) < 3:
        print("Usage: python prepare_json.py <input.json> <output_local.json>")
        print("Example: python prepare_json.py json_files/sample5.json json_files/sample5_local.json")
        sys.exit(1)
    
    # Fetch master data for HP resolution
    _fetch_master_data()
    
    main(sys.argv[1], sys.argv[2])
