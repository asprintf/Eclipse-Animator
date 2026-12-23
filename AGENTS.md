# Eclipse Animator Repository Guidelines

## 1. Plugin Source & Sync Workflow
- **Do not use `InsertService:LoadAsset` in Studio:** Studio blocks loading paid Creator Store plugins in unpublished places.
- **Source of Truth:** Roblox Studio automatically updates installed plugins on launch. Locate the latest installed `Plugin.rbxm` on the host system:
  - **Linux (Vinegar Flatpak):**  
    `~/.var/app/org.vinegarhq.Vinegar/data/vinegar/prefixes/studio/drive_c/users/<user>/AppData/Local/Roblox/<userId>/InstalledPlugins/86116556258301/*/Plugin.rbxm`
  - **Linux (Vinegar native / Wine):**  
    `~/.local/share/vinegar/prefixes/studio/drive_c/users/<user>/AppData/Local/Roblox/<userId>/InstalledPlugins/86116556258301/*/Plugin.rbxm`
  - **Windows:**  
    `%LOCALAPPDATA%\Roblox\<userId>\InstalledPlugins\86116556258301\*\Plugin.rbxm`
  - **macOS:**  
    `~/Library/Application Support/Roblox/InstalledPlugins/86116556258301/*/Plugin.rbxm`

- **Sync Procedure:**
  1. Inspect upstream status with `python3 tools/track_releases.py` or locate the latest installed `Plugin.rbxm` and inspect version attributes against current `HEAD`.
  2. Copy it to repo root as `Eclipse Animator.rbxm`.
  3. Run `rojo syncback --input "Eclipse Animator.rbxm" --non-interactive default.project.json`.
  4. Run `lune run tools/unpack.luau` to unpack `Core`, `Geometry`, and `Rigging` into `.luau` files.
  5. Verify build with `rojo build default.project.json -o "Eclipse Animator.rbxm"`.
  6. Update `releases.json` with `python3 tools/track_releases.py --update` and commit using the Roblox Creator Store publish timestamp (`lastUpdated`) for both `GIT_AUTHOR_DATE` and `GIT_COMMITTER_DATE`.

- **Release Tracking & Automation:**
  - `releases.json`: Tracked ledger recording the latest verified upstream version and timestamp.
  - `tools/track_releases.py`: Standalone CLI tool to query Roblox Creator Store API with retry backoff and version normalization.
  - `asprintf/Eclipse-Animator-Tracker`: Public companion repository running 24/7 background scheduled workflow (every 30m) with unlimited Actions minutes, creating issue alerts on new builds and maintaining upstream release history. Note: GitHub disables scheduled workflows after 60 days of repo inactivity.

## 2. File System & Case Preservation
- Ensure Git treats file paths case-sensitively: `git config core.ignorecase false`.
- Do not commit container `.rbxm` files (`Core.rbxm`, `Geometry.rbxm`, `Rigging.rbxm`). They must always be unpacked into `.luau` source modules (allowing `Cache.luau` and `cache.luau`, `Rig.luau` and `rig.luau`, etc. to be tracked as readable text diffs).
- Visual UI trees (`Eclipse.rbxm` and `Miscellaneous.rbxm`) are `ScreenGui` instances and stay `.rbxm`.

## 3. Commit Message Invariants
- **Do not use Conventional Commits:** Never use `feat:`, `fix:`, `refactor:`, etc.
- **Release Subjects:** Use plain `v<build>` tags (e.g. `v10959`, `v10961`).
- **Tooling Subjects:** Use direct sentences (e.g. `Add check-version probe`).
- **Release Commit Dates:** Always set both `GIT_AUTHOR_DATE` and `GIT_COMMITTER_DATE` to the Roblox Creator Store publish timestamp (`lastUpdated` in `releases.json`, UTC ISO-8601 format without fractional seconds, e.g. `GIT_AUTHOR_DATE="2026-12-21T01:32:23Z" GIT_COMMITTER_DATE="2026-12-21T01:32:23Z"`).
- **Release Body Format:**
  - High-level architectural summary of upstream changes.
  - `Removed <N> modules (-<lines> lines):` with module bullet points.
  - `Added <N> modules:` with purpose bullet points.
  - `Modified <N> files (+<add> / -<del> lines), led by ...`
  - Verification note confirming `rojo build` success.

## 4. Execution Discipline
- Never run speculative or destructive commands (e.g. history rewrites, resets, rm) without explaining and confirming first.
- Keep tool executions focused, transparent, and minimal.
