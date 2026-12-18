# Contributing to Settled Shores

## Workflow

1. Branch from the current `main` and keep each change focused.
2. Preserve existing save formats and generator versions; new worlds may use a version bump, but old saves must keep loading.
3. Update the relevant guide in `docs/` when behavior, controls, architecture or compatibility changes.
4. Commit generated Godot `.uid` files alongside new or renamed scripts. Do not commit `godot/.godot/` caches, `task.md`, `report.md`, credentials or unauthorized third-party assets. Models, textures and animations must be original; audio provenance and permitted third-party assets are recorded in `godot/assets/audio/CREDITS.md`.
5. Run the checks below, then open a pull request targeting `main`.
6. Wait for the **Headless tests** CI check and maintainer review before merging. Do not merge your own pull request unless a maintainer asks you to.

## Running tests locally

Initialize the project once, then run the complete suite:

```text
godot --headless --path godot --import
godot --headless --path godot --script res://tests/run_tests.gd
```

The suite must finish with `N checks, 0 failures` and exit code 0. Do not weaken, skip or delete assertions to make a change pass. Add focused regression coverage for behavior changes. The optional focused LLM suite uses the mock provider and no network:

```text
godot --headless --path godot --script res://tests/run_llm.gd
```

A windowed run can exercise renderer behavior on a desktop with OpenGL 3.3:

```text
godot --path godot --resolution 1280x720 --windowed --script res://tests/run_tests.gd
```

## Pull requests

Describe what changed and why, list the checks you ran, and note any save-compatibility or manual-verification impact. Keep unrelated refactors out of gameplay fixes. If a change needs graphical or performance verification you could not perform, say so plainly and include reproduction steps rather than claiming it was verified.

External fork pull requests run through the normal `pull_request` event with read-only repository permissions and no secrets. The CI job downloads its pinned Godot build publicly; it does not execute untrusted code with privileged credentials.

See the [development guide](docs/DEVELOPMENT.md) for CI details, the [architecture guide](docs/ARCHITECTURE.md) for system contracts, and the [gameplay guide](docs/GAMEPLAY.md) for controls and save behavior.
