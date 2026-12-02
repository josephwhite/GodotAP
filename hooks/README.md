# GodotAP downpatch-3.6.0 Hooks

Scripts/tooling/CI to help with developing GodotAP for Godot 3.6.

## Files
- `pre-commit-relativize.ps1` - Enforce relative paths for ext_resource
- `pre-commit-gdtoolkit.ps1` - GDScript linting
- `test-godot-versions.ps1` - Run GUT against Godot 3.x releases in Docker

## Notes
- Should include branch name check parameters.
    - CI states branch names must start with `downpatch-3.6.0`.
- Can be ran directly or as pre-commit.
- `gdformat` is an AST pretty-printer that can discard author line breaks and wrapping.

### Docker
- The docker container copies GUT into `addons/gut` when missing or when the local copy uses Godot 4 import paths.
- It imports assets when the cache is missing.
- It compiles every script with `tests/tools/check_scripts.gd` before GUT, then optionally boots the main scene with `-Smoke`.
- `test-godot-versions.ps1` runs each release against a throwaway copy by default; use `-InPlace` to run in the checkout.
    - A Godot editor import pass can rewrite `project.godot`, `.import` files, and `.tscn`/`.tres` `ext_resource` paths.
    - Per-version copies also keep `.import` caches from different engine versions apart.
    - A work copy contains tracked plus non-ignored untracked files; ignored caches and stray work copies stay out.
    - GUT 7.4.3 covers every tested release; edit `$gutVersion` in the script only for a future exception.
