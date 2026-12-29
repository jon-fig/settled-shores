# Godot 4.8 Documentation and Asset Provenance — Branch Changelog

Branch: `chore/docs-godot-48-and-provenance`.

This changelog covers the documentation, provenance and CI workflow changes on
the branch.

## Commits

- `5048ffe` — `docs(changelog): record spectate showcase branch`
  - Add the feature changelog for merged PR #31, including its merge hash,
    spectate showcase and shuffle behavior, food soft cap, tests and visual
    verification status.
- `d8017d5` —
  `chore(docs): bump Godot references to 4.8 and clarify AI asset provenance`
  - Update Godot references in the README and documentation to 4.8 while
    preserving historical performance measurements without misattributing
    their engine version.
  - Record owner-confirmed provenance for the runtime image atlases, family
    item SVG, placeholder project icon and excluded ChatGPT concept sheets.
  - Replace the unresolved provenance section with the requested licensing
    note and retain `godot/assets/audio/CREDITS.md` as the third-party audio
    source of truth.
- `c021809` — `ci: run headless tests on Godot 4.8`
  - Pin GitHub Actions to the official `4.8-stable` Linux x86_64 release and
    its SHA-512 from the release checksum file.
- `2a0f53f` — `docs(license): add code-only MIT license`
  - Add the root MIT license for original source code, explicitly excluding
    visual/audio media and pointing to their provenance and credit records.

## Follow-up license

- Add a root `LICENSE` with the MIT grant scoped to original source code only.
  It expressly excludes image, audio and other media assets, and points to the
  asset provenance and third-party audio credits documents.

## Verification

- `godot --headless --path godot --import` — passed with Godot 4.8.
- `godot --headless --path godot --script res://tests/run_tests.gd` —
  **5,114 checks, 0 failures**.
- `git diff --check` — passed.

Source report: `logs/2026-12-29/docs-godot-48-provenance.md` (local archive).
