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
  1. Locate the latest installed `Plugin.rbxm` and inspect its version attributes against current `HEAD`.
  2. Copy it to repo root as `Eclipse Animator.rbxm`.
  3. Run `rojo syncback --input "Eclipse Animator.rbxm" --non-interactive default.project.json`.
  4. Run `lune run tools/unpack.luau` to unpack `Core`, `Geometry`, and `Rigging` into `.luau` files.
  5. Verify build with `rojo build default.project.json -o "Eclipse Animator.rbxm"`.

## 2. File System & Case Preservation
- Ensure Git treats file paths case-sensitively: `git config core.ignorecase false`.
- Do not commit container `.rbxm` files (`Core.rbxm`, `Geometry.rbxm`, `Rigging.rbxm`). They must always be unpacked into `.luau` source modules (allowing `Cache.luau` and `cache.luau`, `Rig.luau` and `rig.luau`, etc. to be tracked as readable text diffs).
- Visual UI trees (`Eclipse.rbxm` and `Miscellaneous.rbxm`) are `ScreenGui` instances and stay `.rbxm`.

## 3. Commit Message Invariants
- **Do not use Conventional Commits:** Never use `feat:`, `fix:`, `refactor:`, etc.
- **Release Subjects:** Use plain `v<build>` tags (e.g. `v10959`, `v10961`).
- **Tooling Subjects:** Use direct sentences (e.g. `Add check-version probe`).
- **Release Body Format:**
  - High-level architectural summary of upstream changes.
  - `Removed <N> modules (-<lines> lines):` with module bullet points.
  - `Added <N> modules:` with purpose bullet points.
  - `Modified <N> files (+<add> / -<del> lines), led by ...`
  - Verification note confirming `rojo build` success.

## 4. Execution Discipline
- Never run speculative or destructive commands (e.g. history rewrites, resets, rm) without explaining and confirming first.
- Keep tool executions focused, transparent, and minimal.
