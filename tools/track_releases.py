#!/usr/bin/env python3
import json
import os
import re
import sys
import urllib.request
from datetime import datetime, timezone

ASSET_ID = 86116556258301
RELEASES_FILE = os.path.join(os.path.dirname(__file__), "..", "releases.json")

def fetch_asset_details(asset_id: int) -> dict:
    url = f"https://economy.roblox.com/v2/assets/{asset_id}/details"
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
            "Accept": "application/json",
        },
    )
    with urllib.request.urlopen(req, timeout=15) as resp:
        return json.loads(resp.read().decode("utf-8"))

def extract_version(description: str) -> str:
    match = re.search(r"\b(v[0-9]+(?:\.[0-9]+)*)\b", description, re.IGNORECASE)
    if match:
        return match.group(1)
    return "unknown"

def set_github_output(key: str, value: str):
    output_path = os.environ.get("GITHUB_OUTPUT")
    if output_path and os.path.exists(output_path):
        with open(output_path, "a", encoding="utf-8") as f:
            f.write(f"{key}={value}\n")

def main():
    update_file = "--update" in sys.argv

    if not os.path.exists(RELEASES_FILE):
        releases_data = {
            "assetId": ASSET_ID,
            "name": "Eclipse Animator",
            "version": "",
            "lastUpdated": "",
            "history": [],
        }
    else:
        with open(RELEASES_FILE, "r", encoding="utf-8") as f:
            releases_data = json.load(f)

    print(f"Checking Creator Store asset {ASSET_ID}...")
    details = fetch_asset_details(ASSET_ID)
    current_updated = details.get("Updated", "")
    description = details.get("Description", "")
    name = details.get("Name", "Eclipse Animator")
    current_version = extract_version(description)

    last_updated = releases_data.get("lastUpdated", "")
    print(f"Upstream Updated: {current_updated}")
    print(f"Recorded Updated: {last_updated}")
    print(f"Upstream Version: {current_version}")

    has_update = (current_updated != last_updated) and bool(current_updated)

    set_github_output("has_update", "true" if has_update else "false")
    set_github_output("version", current_version)
    set_github_output("updated", current_updated)
    set_github_output("name", name)

    if has_update:
        print(f"\n[!] New upstream update detected: {current_version} ({current_updated})")
        if update_file:
            releases_data["lastUpdated"] = current_updated
            releases_data["version"] = current_version
            releases_data["name"] = name
            now_iso = datetime.now(timezone.utc).isoformat()
            releases_data.setdefault("history", []).append({
                "version": current_version,
                "updated": current_updated,
                "recordedAt": now_iso,
            })
            with open(RELEASES_FILE, "w", encoding="utf-8") as f:
                json.dump(releases_data, f, indent=2)
                f.write("\n")
            print(f"Updated {RELEASES_FILE}")
    else:
        print("\n[=] Upstream is up to date.")

if __name__ == "__main__":
    main()
