# Agriculture

Farming is a renewable, data-driven gameplay loop shared by the player and
villagers. Voxel IDs own farmland and plant occupancy; a sparse `Agriculture`
index owns calendar progress, moisture and reservations. Growth is driven by
simulation minutes, not rendered frames.

## Crop definitions

Definitions live in `godot/scripts/agriculture/crops.gd` (`Crops.TYPES`). Durations are
in game minutes (`SimulationClock.DAY_MINUTES` per in-game day).

| Crop | Planting item | Maturity | Stages | Harvest yield | Regrowth |
| --- | --- | ---: | ---: | --- | --- |
| Wheat | `wheat_seed` | 3 days | 4 | 2 wheat + 2 seeds | none (plant removed) |
| Carrots | `carrot` | 2 days | 4 | 3 carrots | none |
| Potatoes | `potato` | 3 days | 4 | 3 potatoes | none |
| Tomatoes | `tomato_seed` | 4 days | 4 | 3 tomatoes + 1 seed | resets to stage 2; shorter second harvest |

Nutrition lives in one table, `SurvivalBalance.NUTRITION` in
`godot/scripts/survival/survival_balance.gd` (carrots 8 satiety, potatoes 12,
tomatoes 6, wheat 3), and restores gradually after consumption. Fresh crops
remain plantable food, so harvesting never turns a seed into a lost meal. Wheat
has no flour or bread chain in this round.

Tilling and crop harvesting are sustained interactions shared with the player.
A hoe stroke takes 1.2 seconds and picking a mature crop 0.8 seconds; planting,
watering and bucket work keep their short 0.8 second stroke. Durations come from
`SurvivalBalance` so a player and a villager work a plot at the same pace.

### Obtaining planting materials

No generator changes were needed. Harvesting `TALL_GRASS` yields wheat seeds,
red flowers yield tomato seeds, blue flowers yield potatoes and yellow flowers
yield carrots. Wheat and tomato harvests also return seeds, so those crops are
renewable. One hotbar slot is reserved as a meal, so seed food is not silently
eaten when other food is available.

## Soil and tools

- A stone hoe (`stone` 2 + `stick` 2) tills clear grass or dirt into `FARMLAND`.
  Its first-person model has its own flat blade pointing away from the player;
  the villager's held hoe keeps the simpler handle-local mesh.
- Dry and moist farmland use different instanced overlays; crop stages reuse four
  shared meshes per crop. All are chunk-batched `MultiMesh` instances with one
  shared vertex-colour material — no per-plant nodes or shaders.
- Planting requires tilled soil, the correct planting item and no actor standing
  in the planting space. A seedling with no growth is treated as empty: planting
  again replaces that crop voxel in the same inventory transaction, so a seed
  planted in dry soil (where it would otherwise stay at stage zero forever) can
  be swapped for another crop. Once growth has started, the plot reports which
  crop is growing and must be harvested before replanting.
- Destroying the supporting farmland removes the crop through the existing
  dangling-decoration pass and the farm index.
- A covering or replacement block above farmland prevents planting and is
  reflected in the plot status.

## Watering and irrigation

- **Manual:** holding a filled water bucket, right-click farmland uses one water
  bucket and produces an empty bucket. No water voxel is placed, so sources are
  neither created nor duplicated. Existing bucket fill and pour behaviour is
  unchanged.
- **Passive:** farmland within three horizontal blocks and one vertical block of
  source or flowing water is irrigated. Water additions and removals are
  reported to the farm through the normal world-edit callback, so soil becomes
  moist again when water returns. The scan uses per-chunk plot buckets, never a
  whole-world sweep.
- One manual watering supplies 36 in-game hours of moisture. Irrigated plots
  stay moist. Dry soil suspends growth but does not kill the crop.

## Controls

| Action | Input |
| --- | --- |
| Equip/use hoe, bucket or planting item | Number keys / inventory, then left click to till or harvest, right click to plant or water |
| Fill bucket | Right click a full source with an empty bucket |
| Pour bucket | Right click a clear cell with a filled bucket |
| Water farmland | Right click farmland with a filled bucket |
| Inspect a plot | `farm_info X Y Z` (developer console) |

Hoe, empty bucket and filled bucket use dedicated first-person models. When a
tool model is shown, the bare hand is hidden; an empty hotbar slot restores the
normal bare-hand view.

## Growth and simulation

`Agriculture.advance(minutes)` accumulates calendar minutes into 15-minute
buckets. At 16× simulation speed a bucket can elapse every frame, so only a
rotating slice of up to 64 plots is settled per bucket; per-plot queries settle
on demand. `time_advance` calls `settle_all()` once so a developer calendar jump
applies every plot exactly once. Growth is persisted as per-plot accumulated
minutes, so closing the game cannot advance crops.

## Villager agriculture

`till`, `plant`, `water`, `harvest` and `fill_bucket` are validated actions in
the shared executor (`VillagerTasks`), used by deterministic controllers, LLM
controllers and `npc_action` / the developer bridge. Villagers must equip the
hoe or bucket, carry the planting item, navigate to a reachable adjacent work
cell and pass the same `FarmActions.validate` checks as the player. Work
positions include ordinary level ground one block above and beside the soil,
not only stepped terrain; `VillagerFarming.work_stands()` is the shared bounded
candidate search. Plot
reservations use weak references and are released on completion or actor
removal. Deterministic gardening is bounded to four local plots and eight per
village; gardeners do not wait beside immature crops.

LLM controllers expose the same actions through `LlmDecision.ALLOWED_ACTIONS`,
compact farm observations (up to three nearby plots with maturity, moisture,
irrigation and time left; up to three tillable cells; carried planting materials
and tools) and token-efficient prompt examples. No live provider request is
required for automated tests.

## Persistence

Farmland and crops remain voxel bytes, so old saves load normally. An optional
`agriculture` key stores `[x, y, z, crop, growth_minutes, moisture_minutes]` per
plot and is strictly cross-checked against voxel bytes on load. Observation
speed, manual controller state and session timers are never saved.

## Performance architecture

Growth is batched; visual batches are uploaded at most two dirty chunks per
frame. Irrigation invalidation is limited to plots near a changed water cell.
The profiler exposes `farm_growth`, `farm_plots`, `farm_plots_settled` and
`farm_visuals`. See `docs/PERFORMANCE.md` for measured workloads.

## Adding a future crop

1. Append a new block ID in `Blocks` and record it in `Items.HARVEST`.
2. Add one entry to `Crops.TYPES` with seed item, duration, stages, moisture
   requirement, yields and optional regrow stage.
3. Add atlas cells in `godot/assets/items/family.svg` and a stage mesh in
   `FarmArt.batches()` (extend the broadleaf family where it fits).
4. Add food properties in `Items.DEFINITIONS` if the crop is edible.
5. Add regression coverage in `godot/tests/test_agriculture.gd`.

Seasons, fertilizer, cooking, livestock and advanced irrigation are explicitly
out of scope.

## Known limitations

- `Blocks.is_crop()` currently recognises the contiguous wheat–tomato ID range;
  a future crop appended after that range also needs this predicate extended.
- Crop type and food properties live in two tables (`Crops.TYPES` and
  `Items.DEFINITIONS`).
- A calendar jump invalidates LLM decisions but intentionally starts no new
  external request; the next normal idle window may still ask.
- Visual verification is from captured frames; motion of crop stages is not
  animated by growth, only by the existing plant shader where applicable.
