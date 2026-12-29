# Spectate Showcase and Berry Gathering Soft Cap — Branch Changelog

Branch: `feature/spectate-showcase-and-berry-cap`.

Merged into `main` on 2026-12-29 by PR #31:
`c3e8ca14100ca60a9bfe2f3d7987423a8ae87126`.

Branch commits:

- `856fe31125d1b70549119fc2aed6107449dd4704`
  (`feat(spectate,npc): add spectate showcase UI, shuffle cycling, and 24-unit food soft cap`)
- `8bd4bd22bcde5b30184ad577b285bbdf456e4ac2`
  (`chore(godot): update project feature version to 4.8`)
- `6148899f398849ac81bacdf80c00bac3ba0d8c03`
  (`test(spectate): isolate showcase fixture lifecycle`)

## Spectator showcase and shuffle

- Reuse the bottom-left survival card during spectate to show the followed
  villager's name, live satiety/hydration/energy bars, current task and a compact
  food/tool inventory summary.
- Hide player hotbar, bottom-center controls, interaction/action prompts,
  crosshair and the followed villager's floating nametag. Keep the clock visible
  and leave FPS/XYZ overlay state under its existing manual toggles. Restore the
  player HUD, camera/input and nametags on stop, Escape, removal or session reset.
- Extend the console command to `spectate ID|off|stop` and
  `spectate shuffle [seconds]`. Shuffle defaults to 18 real seconds, rejects
  nonpositive/nonfinite intervals, skips dead villagers, gives active work
  preference within each round and still visits idle living villagers.
- Document commands and presentation in `docs/DEVELOPER_TESTING.md`.

## Berry / food soft cap

- Bound deterministic fallback/background `food` gathering at **24 carried
  food-category items**, matching the existing 24-unit wood and stone soft caps.
- The cap is a stocking threshold only: it does not discard inventory or block
  urgent eating and low-food gathering. It does not change seeds, world
  generation, nutrition or survival drain rates.
- Document the behavior in `docs/NPC_SYSTEM.md`.

## Tests and verification

- Add focused coverage in `godot/tests/test_survival.gd` for food-cap behavior,
  urgent hunger, spectator shuffle/target restoration and HUD presentation.
- The focused survival suite passed **625 checks, 0 failures**.
- GitHub Actions full headless CI passed **5,114 checks, 0 failures** on the
  merged branch. The follow-up test commit keeps the temporary HUD/model fixture
  out of deferred `_ready` processing and prevents its camera from affecting
  later suites.
- Godot import and `git diff --check` passed. Project feature metadata is now
  Godot 4.8.
- Windowed HUD appearance, camera framing and mouse feel remain visually
  unverified.
