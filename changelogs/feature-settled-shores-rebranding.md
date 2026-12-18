# Settled Shores Rebranding — Branch Changelog

Branch: `feature/settled-shores-rebranding` (explicitly named in the source).
Source: `rebranding.md` (archived locally in logs/undated/rebranding.md).
Date: **Undated**; no milestone date appears in the report. Verification below
is historical, not a new test run.

## Undated — Rename Good Blocks to Settled Shores

Start from `d2678f4` (graphical fidelity overhaul merge on `main`).

- `aa365f2 chore(rebrand): rename project to Settled Shores`: update application
  name/description, Main Menu title/subtitle, save metadata, active LLM/UI/dev
  wording, and application identity references.
- `12899a2 fix(persistence): preserve user data across project rebranding`:
  add `scripts/core/user_data_migration.gd` to copy legacy application data into
  the renamed Godot `user://` directory once. Derive the old path from the
  current parent, recurse without overwriting existing destinations, retain
  the old directory, and mark completion. Skip real-data migration during tests.
- `37a102f docs: update documentation for Settled Shores`: update README,
  contributor/agent/art guidance and development/gameplay/meshing references.
  Original concept-art filenames and deliberate compatibility references retain
  the old name. Final hash: `37a102ff04d9bde8279147ffe5b5ed0e65c78653`.
- Main files: `project.godot`, `scripts/ui/main_menu.gd`,
  `scripts/world/save_manager.gd`, `scripts/core/user_data_migration.gd`, active
  text/docs, and `tests/test_user_data_migration.gd`.
- Preserve save formats, generator versions, and gameplay serialization.
  Default directory enumeration does not migrate hidden legacy files; synthetic
  fixtures, rather than the owner's actual data, verified migration behavior.
- Recorded import and **3,479 checks, 0 failures** passed. A windowed menu
  capture showed the new title and subtitle.
