extends RefCounted
## Focused checks for settlement hearths, registry persistence and the new
## LLM settlement actions.

func run(tf: TestFramework) -> void:
	tf.begin_suite("Settlement hearths, registry and LLM settlement actions")
	_data(tf)
	_hearth_placement(tf)
	_registry_membership(tf)
	_restore_identity_and_fuel_recovery(tf)
	_llm_actions(tf)
	_gemini_provider(tf)

func _world() -> VoxelWorld:
	var world := VoxelWorld.new()
	world.chunks_x = 1
	world.chunks_z = 1
	var chunk := Chunk.new(Vector2i.ZERO)
	world.chunks[Vector2i.ZERO] = chunk
	for x in range(WorldConfig.CHUNK_SIZE):
		for z in range(WorldConfig.CHUNK_SIZE):
			chunk.set_block(Vector3i(x, 10, z), Blocks.GRASS)
	world.spawn_position = Vector3(8.5, 11.0, 8.5)
	return world

func _data(tf: TestFramework) -> void:
	tf.equal(Items.DEFINITIONS.has("settlement_hearth"), true, "the settlement_hearth item exists")
	tf.equal(Items.DEFINITIONS["settlement_hearth"].name, "Settlement hearth", "the settlement_hearth item name")
	tf.equal(Recipes.DEFINITIONS.has("settlement_hearth"), true, "the settlement_hearth recipe exists")
	tf.equal(Recipes.DEFINITIONS["settlement_hearth"].cost["cobblestone"], 12, "the hearth recipe needs 12 cobblestone")
	tf.equal(Recipes.DEFINITIONS["settlement_hearth"].cost["log"], 6, "the hearth recipe needs 6 logs")
	tf.equal(SurvivalBalance.CRAFT_SECONDS["settlement_hearth"], 8.0, "the hearth crafts in 8 seconds")
	tf.equal(FireBalance.HEARTH_INITIAL_FUEL, 360.0, "hearth initial stored fuel is 360 seconds")
	tf.equal(FireBalance.HEARTH_FUEL_CAPACITY, 900.0, "hearth fuel capacity is 900 seconds")
	tf.equal(FireSources.capacity_for_kind("hearth"), 900.0, "hearth capacity uses the hearth capacity")
	tf.check(FireSources.kinds().has("hearth"), "hearth is a supported fire source kind")

func _hearth_placement(tf: TestFramework) -> void:
	var world := _world()
	var cell := Vector3i(8, 11, 8)
	var placed := world.place_settlement_hearth(cell)
	tf.check(placed, "a settlement hearth places on clear ground")
	tf.equal(world.fire_sources.kind_at(cell), "hearth", "the hearth fire source has kind hearth")
	var state: FireState = world.fire_sources.get_state(cell)
	tf.check(state != null, "the hearth has a fire state")
	if state != null:
		tf.check(is_equal_approx(state.stored_fuel, FireBalance.HEARTH_INITIAL_FUEL), "the hearth starts with 360 seconds of stored fuel")
		tf.check(is_equal_approx(state.fuel_capacity, FireBalance.HEARTH_FUEL_CAPACITY), "the hearth capacity is 900 seconds")
	var settlement := world.settlement_at_cell(cell)
	tf.check(not settlement.is_empty(), "the hearth registers a settlement")
	tf.equal(String(settlement.get("id", "")), "settlement_1", "the settlement id is settlement_1")
	tf.equal(String(settlement.get("name", "")), "Settlement 1", "the settlement default name")
	var home_target := SettlementRegistry.home_target_cell(world, settlement, "villager_a")
	tf.check(home_target != cell, "the home target is not the hearth cell")
	if world.is_inside(home_target):
		tf.check(world.is_walkable(home_target), "the home target is walkable")
	tf.check(world.place_settlement_hearth(cell) == false, "a hearth cannot be placed on an occupied cell")
	var second := world.place_settlement_hearth(Vector3i(8, 11, 9))
	tf.check(second, "a second hearth places on a free cell")
	world.assign_villager_home("villager_a", String(settlement.id))
	tf.check(world.remove_settlement_hearth(cell), "a settlement hearth can be dismantled")
	tf.equal(world.settlements.count(), 1, "removing the hearth removes the settlement")
	tf.equal(world.fire_sources.kind_at(cell), "", "removing the hearth removes the fire source")
	tf.check(world.home_settlement("villager_a").is_empty(), "dismantling a hearth clears its members' home references")
	var hearth_drops := 0
	var fuel_seconds := 0.0
	for drop: Node in world.drops.values():
		var item := String(drop.get_meta("item"))
		var count := int(drop.get_meta("count"))
		if item == "settlement_hearth":
			hearth_drops += count
		fuel_seconds += FireBalance.fuel_seconds(item) * count
	tf.equal(hearth_drops, 1, "dismantling returns the hearth item once")
	tf.equal(fuel_seconds, FireBalance.HEARTH_INITIAL_FUEL, "dismantling returns the stored fuel value")
	world.free()

func _registry_membership(tf: TestFramework) -> void:
	var registry := SettlementRegistry.new()
	var cell := Vector3i(4, 11, 4)
	var id := registry.create(cell)
	tf.equal(id, "settlement_1", "registry create returns settlement_1")
	tf.equal(registry.create(cell), "settlement_2", "registry create returns settlement_2")
	tf.equal(registry.rename(id, "Hearth Village"), "", "registry rename works")
	tf.equal(String(registry.get_settlement(id).name), "Hearth Village", "the renamed settlement name")
	tf.equal(registry.assign("villager_a", id), "", "assigning a villager to a settlement works")
	tf.equal(registry.assign("villager_b", id), "", "a second villager can join")
	tf.not_equal(registry.assign("villager_a", "settlement_2"), "", "a villager keeps one home settlement")
	tf.equal(String(registry.home_of("villager_a").id), id, "home_of finds the home settlement")
	tf.check(registry.home_of("villager_c").is_empty(), "an unassigned villager has no home")
	tf.equal(registry.rename(id, ""), "A name is required.", "renaming without a name fails")
	registry.remove(id)
	tf.equal(registry.count(), 1, "removing a settlement removes it")
	var rows := registry.save_data()
	tf.equal(rows.size(), 1, "save rows count")
	var restored := SettlementRegistry.new()
	tf.equal(restored.restore(rows), "", "restore accepts valid rows")
	tf.equal(String(restored.get_settlement("settlement_2").name), "Settlement 2", "restore keeps the settlement name after an earlier settlement was removed")
	tf.equal(SettlementRegistry.validate_saved(rows), "", "validate_saved accepts valid rows")
	var bad := rows.duplicate(true)
	bad[0]["radius"] = 0
	tf.not_equal(SettlementRegistry.validate_saved(bad), "", "validate_saved rejects an invalid radius")
	var duplicate_member := rows.duplicate(true)
	duplicate_member[0]["members"] = ["villager_a", "villager_a"]
	tf.not_equal(SettlementRegistry.validate_saved(duplicate_member), "", "validate_saved rejects duplicate membership")

func _restore_identity_and_fuel_recovery(tf: TestFramework) -> void:
	var registry := SettlementRegistry.new()
	registry.create(Vector3i(1, 2, 1))
	registry.create(Vector3i(3, 2, 3))
	var rows := registry.save_data()
	var restored := SettlementRegistry.new()
	tf.equal(restored.restore(rows), "", "registry restores saved settlements")
	tf.equal(restored.create(Vector3i(5, 2, 5)), "settlement_3", "new IDs do not collide after restoring")
	var fire_world := _world()
	var fire_cell := Vector3i(8, 11, 8)
	fire_world.place_settlement_hearth(fire_cell)
	var saved_fires := fire_world.fire_sources.save_data()
	var restored_world := _world()
	tf.equal(restored_world.fire_sources.restore(restored_world, saved_fires), "", "fire source identity restores")
	tf.check(restored_world.fire_sources.place(restored_world, Vector3i(9, 11, 8), 0, 360.0, "hearth"), "a hearth can be placed after a fire state restore")
	tf.equal(String(restored_world.fire_sources.entries[Vector3i(9, 11, 8)].id), "hearth_2", "restored hearth identities do not collide")
	fire_world.free()
	restored_world.free()
	var recovery := FireBalance.items_for_seconds(900.0)
	var recovered_seconds := 0.0
	for stack: Dictionary in recovery:
		tf.check(int(stack.count) <= int(Items.DEFINITIONS[String(stack.item)].stack), "recovered fire fuel respects item stack capacity")
		recovered_seconds += FireBalance.fuel_seconds(String(stack.item)) * int(stack.count)
	tf.check(recovered_seconds <= 900.0, "hearth dismantling never returns more fuel time than stored")
	tf.equal(recovered_seconds, 900.0, "hearth fuel recovery is exact for full capacity")

func _llm_actions(tf: TestFramework) -> void:
	var ok := LlmDecision.evaluate('{"action":"return_home"}', "villager_a")
	tf.check(bool(ok.get("ok")), "return_home is an allowed LLM action")
	var hearth := LlmDecision.evaluate('{"action":"tend_hearth","fire":[8,11,8]}', "villager_a")
	tf.check(bool(hearth.get("ok")), "tend_hearth accepts an optional hearth cell")
	tf.equal(VillagerTasks.validate_request({"action": "tend_hearth", "fire": [1, 2]}), "Expected three coordinates for fire.", "tend_hearth rejects a two-coordinate fire")
	var assign := LlmDecision.evaluate('{"action":"assign_home","settlement":"settlement_1"}', "villager_a")
	tf.check(not bool(assign.get("ok")), "LLM decisions cannot silently assign settlement membership")
	var name := LlmDecision.evaluate('{"action":"name_settlement","name":"Hearth Village"}', "villager_a")
	tf.check(not bool(name.get("ok")), "LLM decisions cannot rename a settlement")
	var unknown := LlmDecision.evaluate('{"action":"settlement_hearth"}', "villager_a")
	tf.check(not bool(unknown.get("ok")), "an unknown LLM action is rejected")
	var extra := LlmDecision.evaluate('{"action":"return_home","nope":1}', "villager_a")
	tf.check(not bool(extra.get("ok")), "an unknown LLM decision field is rejected")
	tf.equal(VillagerTasks.validate_request({"action": "return_home"}), "", "VillagerTasks accepts return_home")

func _gemini_provider(tf: TestFramework) -> void:
	tf.equal(LlmConfig.is_provider("gemini"), true, "gemini is a known provider")
	tf.equal(LlmConfig.env_var_for("gemini"), "GEMINI_API_KEY", "gemini uses GEMINI_API_KEY")
	tf.equal(LlmConfig.base_url_for("gemini"), "https://generativelanguage.googleapis.com/v1beta/openai/", "gemini base url")
	var provider := GeminiProvider.new()
	tf.equal(provider.provider_id, "gemini", "GeminiProvider id")
	tf.equal(provider.env_var, "GEMINI_API_KEY", "GeminiProvider env var")
	tf.equal(provider.supports_json_mode, true, "Gemini supports json mode")
	provider.model = "fixture-model"
	var request_body: Dictionary = JSON.parse_string(provider.build_request("system", "observation").body)
	tf.equal(request_body.get("response_format", {}).get("type", ""), "json_object", "Gemini uses JSON object mode with the compatibility endpoint")
	var fixture := {"choices": [{"message": {"content": "{\"action\":\"wait\"}"}, "finish_reason": "stop"}], "usage": {"prompt_tokens": 40, "completion_tokens": 8, "total_tokens": 48, "completion_tokens_details": {"reasoning_tokens": 2}}}
	var parsed := provider.parse_response(200, JSON.stringify(fixture))
	tf.check(bool(parsed.ok), "Gemini accepts a valid OpenAI-compatible JSON response")
	tf.equal(String(parsed.text), "{\"action\":\"wait\"}", "Gemini response content is extracted")
	tf.equal(int(parsed.usage.input), 40, "Gemini reported input usage is parsed")
	tf.equal(int(parsed.usage.reasoning), 2, "Gemini reasoning usage is exposed when supplied")
	tf.check(bool(parsed.usage.reasoning_reported), "Gemini reasoning availability is distinguished from an estimate")
	var truncated := provider.parse_response(200, JSON.stringify({"choices": [{"message": {"content": ""}, "finish_reason": "length"}]}))
	tf.equal(String(truncated.code), "truncated", "Gemini output truncation is identified and not retried as malformed JSON")
	var safety := provider.parse_response(200, JSON.stringify({"choices": [{"message": {"content": ""}, "finish_reason": "content_filter"}]}))
	tf.equal(String(safety.code), "safety", "Gemini blocked output is surfaced distinctly")
	var uppercase_safety := provider.parse_response(200, JSON.stringify({"choices": [{"message": {"content": ""}, "finish_reason": "SAFETY"}]}))
	tf.equal(String(uppercase_safety.code), "safety", "Gemini safety finish reasons are case-insensitive")
	var empty := provider.parse_response(200, JSON.stringify({"choices": [{"message": {"content": ""}}]}))
	tf.check(not bool(empty.ok) and not bool(empty.retryable), "an empty Gemini choice falls back without a repeated inference loop")
	var without_usage := provider.parse_response(200, JSON.stringify({"choices": [{"message": {"content": "{\"action\":\"wait\"}"}}]}))
	tf.check(not bool(without_usage.usage.reported), "missing Gemini usage is not fabricated")
	var service := LlmVillagerService.new()
	service.configure("gemini", "gemini-2.5-flash", true)
	tf.check(service.provider is GeminiProvider, "LlmService builds a GeminiProvider")
