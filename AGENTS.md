# Agent guide

Repository instructions for coding agents and contributors working on Settled
Shores. Read this before changing anything, then read the guide for the system
you are touching in `docs/`.

The Godot project root is `godot/`; open `godot/project.godot` in the editor.
Run command examples from the repository root. Internal `res://` paths resolve
inside `godot/`; documentation, art references, changelogs and CLI tools stay
at the repository root.

## Visual assets: consult the art references first

**Before creating or modifying any visual asset — model, prop, texture, atlas
cell, material, colour, icon, UI art or character appearance — read
[`art/ART_DIRECTION.md`](art/ART_DIRECTION.md) and open the relevant sheet in
`art/references/`.**

- The identity is **70% stylized low-poly fantasy, 30% cozy voxel**: warm natural
  materials, muted rich colour, readable silhouettes, expressive low-poly
  geometry and performance-friendly assets.
- The sheets are **concept references, not production specifications**. Match
  tone, palette and proportion; do not trace them and do not treat them as an
  asset list.
- The character sheets guide clothing, hair, accessories and appearance only.
  They never justify changing the existing NPC skeleton, rig, proportions or
  animation architecture.
- Stay inside the existing art strategy: shared vertex-colour materials, cached
  meshes, `MultiMesh` vegetation and the item atlas. No new shaders per prop and
  no external mesh files.
- `art/references/` is development material. It contains a `.gdignore` and must
  stay out of exported builds. Do not delete that file or commit imported copies
  of those images elsewhere.

## Source of truth

Voxel data is authoritative for terrain, collision, navigation, harvesting and
placement. Gameplay changes go through the existing world edit, inventory
transaction and task executor APIs so a failed operation cannot leave partial
state. See [architecture](docs/ARCHITECTURE.md),
[gameplay](docs/GAMEPLAY.md), [villagers](docs/NPC_SYSTEM.md) and
[development](docs/DEVELOPMENT.md).

## Required checks

```text
godot --headless --path godot --import
godot --headless --path godot --script res://tests/run_tests.gd
```

The suite must end with `N checks, 0 failures` and exit 0. Never weaken, skip or
delete assertions to make a change pass. Add focused regression coverage for
behaviour changes, and report graphical checks you could not run as unverified
rather than as passing.

## Python tooling environment

Python is used exclusively for auxiliary development tooling. Use the
repository-local `.venv-tools` environment for Python scripts and package
installation. Create it if it does not exist:

```text
python3 -m venv .venv-tools
```

Run tools with `.venv-tools/bin/python` (or activate the environment first).
Do not modify system Python, install packages globally, or bypass externally
managed-environment restrictions. The environment is local-only and must never
be committed.

## Agent workspace

Use the gitignored repository folder `agents/` for all agent-created temporary
files, including logs, screenshots, captures, temporary test harnesses, test
saves and working folders. Create task-organized subfolders inside `agents/` as
needed, and keep these artifacts untracked for local inspection. Do not use
`/tmp` or external cache directories for development artifacts.

- Store temporary `SceneTree` test harnesses, isolated test saves and `TMPDIR`
  overrides in subfolders under `agents/` instead of `/tmp` or the repository
  root.
- The built-in JSONL recorders (`--activity-log` and `--npc-state-log`) write
  timestamped files under `agents/recording/` by default when no explicit path
  is supplied; keep those recordings there.
- Put ad-hoc scratch logs, active agent-run traces/recordings and headless
  simulation outputs in dedicated subfolders under `agents/` (for example
  `agents/recording/` or a task-named folder such as
  `agents/search_investigation/out/`) unless explicitly directed otherwise.

## Repository rules

- Keep changes focused; no unrelated refactors, new survival mechanics or asset
  redesigns.
- Preserve save compatibility and existing generator versions.
- Commit generated `.uid` files with new scripts. Never commit `task.md`,
  `output.md`, `godot/.godot/`, credentials, temporary screenshots or test output.
- No new licence file without the owner's confirmation of copyright holder and
  asset rights.
- Do not merge into `main` or bypass branch protection; open a pull request.

Commit-level technical changes go into tracked `changelogs/<branch-name-with-hyphens>.md` files; cite source logs as local archive references, not repository links.
Archived headless simulation outputs, `.jsonl` traces, and investigations are
kept locally in dated subfolders under `changelogs/logs/`; this directory is
gitignored and its raw files must never be staged or committed. Active agent-run
traces/recordings, built-in JSONL recorder output and ad-hoc scratch logs default
to `agents/` subfolders as described above unless explicitly directed otherwise.
