# Chore: Agents Workspace Guidelines — Branch Changelog

Branch: `chore/agents-workspace-guidelines`.

- Standardize `AGENTS.md` so agent-created temporary files, harnesses, saves,
  logs and recordings use subfolders under the gitignored `agents/` workspace.
- Add `RecordingPaths` so opt-in `--activity-log` and `--npc-state-log` JSONL
  recorders default to timestamped files under `agents/recording/` when no
  explicit path is supplied, while preserving explicit path overrides.
- Route logger test output through `agents/recording/` and add developer-tooling
  coverage for the default recording paths.
- Verification: `godot --headless --path godot --import`; full suite
  **5,092 checks, 0 failures**.
