extends RefCounted
## Focused Phase 2 regression coverage for bounded resource memory,
## failure memory and shared settlement knowledge.

func run(tf: TestFramework) -> void:
	tf.begin_suite("Phase 2 memory, failure and settlement knowledge")

	# --- Individual resource memory ---
	var mem := ResourceMemory.new()
	var cell := Vector3i(4, 0, 4)
	tf.equal(mem.record(cell, "wood", Blocks.WOOD, Vector3i.ZERO, true, 10.0), true, "a discovery stores an available entry")
	tf.equal(mem.has(cell), true, "the recorded cell is known")
	tf.equal(mem.count(), 1, "one entry is stored")
	tf.equal(mem.has_available("wood"), true, "the wood category reports availability")
	tf.equal(mem.record(cell, "wood", Blocks.WOOD, Vector3i.ZERO, true, 20.0), true, "a duplicate discovery stores again")
	tf.equal(mem.count(), 1, "duplicate discovery updates in place")
	tf.equal(mem.get_entry(cell).get("seen"), 20.0, "duplicate discovery refreshes seen")
	tf.equal(mem.get_entry(cell).get("stand"), [], "a missing stand is stored as an empty list")

	var small := ResourceMemory.new(2, 2)
	for i in 4:
		small.record(Vector3i(i, 0, i), "wood", Blocks.WOOD, Vector3i.ZERO, true, 0.0)
	tf.equal(small.count(), 2, "the total entry cap is enforced")

	var cap := ResourceMemory.new(10, 1)
	cap.record(Vector3i(1, 0, 1), "wood", Blocks.WOOD, Vector3i.ZERO, true, 0.0)
	cap.record(Vector3i(2, 0, 2), "wood", Blocks.WOOD, Vector3i.ZERO, true, 0.0)
	cap.record(Vector3i(3, 0, 3), "stone", Blocks.STONE, Vector3i.ZERO, true, 0.0)
	tf.equal(cap.count(), 2, "the per-category cap preserves other categories")

	var cands := ResourceMemory.new()
	cands.record(Vector3i(10, 0, 10), "wood", Blocks.WOOD, Vector3i.ZERO, true, 0.0)
	cands.record(Vector3i(2, 0, 2), "wood", Blocks.WOOD, Vector3i.ZERO, false, 0.0)
	tf.equal(cands.has_available("wood"), true, "one available wood exists")
	var list := cands.candidates("wood", Vector3i(0, 0, 0), 48.0, 6)
	tf.equal(list.size(), 2, "candidates include bounded entries")
	var limited := cands.candidates("wood", Vector3i(0, 0, 0), 48.0, 1)
	tf.equal(limited.size(), 1, "the candidate limit bounds the list")
	tf.equal(cands.candidates("wood", Vector3i(20, 0, 20), 5.0, 6).size(), 0, "candidates respect max distance")
	cands.mark_unavailable(Vector3i(10, 0, 10), 30.0)
	tf.equal(cands.has_available("wood"), false, "depletion rejects the category as available")
	var water := ResourceMemory.new()
	water.record(Vector3i(1, 0, 1), "water", Blocks.FLOW_FIRST, Vector3i.ZERO, true, 0.0)
	tf.equal(water.candidates("water", Vector3i(0, 0, 0), 48.0, 6).size(), 1, "known water is reused without repeating discovery")
	var unreachable := ResourceMemory.new()
	var ucell := Vector3i(7, 0, 7)
	unreachable.record(ucell, "wood", Blocks.WOOD, Vector3i.ZERO, true, 0.0)
	unreachable.mark_failure(ucell, 5.0)
	tf.equal(unreachable.has(ucell) and unreachable.get_entry(ucell).get("available"), true, "route failures keep the entry")
	tf.equal(unreachable.get_entry(ucell).get("failures"), 1, "route failure is counted")

	# --- Failure memory ---
	var fm := FailureMemory.new()
	var fcell := Vector3i(5, 0, 5)
	fm.record_failure("gather", "wood", fcell, "RESOURCE_NOT_FOUND", 0.0)
	tf.equal(fm.is_blocked("gather", "wood", fcell, 0.0), true, "a failure blocks the local retry")
	tf.equal(fm.remaining("gather", "wood", fcell, 0.0) > 0.0, true, "a cooldown is pending")
	tf.equal(fm.is_blocked("gather", "wood", fcell, 1000.0), false, "the cooldown expires")
	fm.record_failure("gather", "wood", fcell, "RESOURCE_NOT_FOUND", 0.0)
	tf.equal(fm.remaining("gather", "wood", fcell, 0.0) > 240.0, true, "consecutive failures grow the cooldown")
	var othercell := Vector3i(50, 0, 50)
	tf.equal(fm.is_blocked("gather", "wood", othercell, 0.0), false, "failures are scoped to the locality bucket")
	fm.record_success("gather", "wood", fcell)
	tf.equal(fm.is_blocked("gather", "wood", fcell, 0.0), false, "a success clears the local record")
	fm.record_failure("gather", "wood", fcell, "CANCELLED", 0.0)
	tf.equal(fm.is_blocked("gather", "wood", fcell, 0.0), false, "CANCELLED is never a failure")
	var fm2 := FailureMemory.new()
	fm2.record_failure("gather", "stone", Vector3i(9, 0, 9), "SEARCH_BUDGET_EXHAUSTED", 0.0)
	tf.equal(fm2.is_blocked("gather", "stone", Vector3i(9, 0, 9), 0.0), true, "budget exhaustion blocks the local retry")
	tf.equal(fm2.remaining("gather", "stone", Vector3i(9, 0, 9), 0.0) < 150.0, true, "budget exhaustion is inconclusive with a shorter cooldown")

	# --- Shared settlement knowledge ---
	var sk := SettlementKnowledge.new()
	var sid := "set_1"
	var sdir := sk.directory(sid, true)
	tf.equal(sdir is ResourceMemory, true, "the settlement directory is created")
	var scell := Vector3i(6, 0, 6)
	tf.equal(sk.record(sid, scell, "wood", Blocks.WOOD, Vector3i.ZERO, true, 0.0), true, "a settlement records a shared discovery")
	tf.equal(sk.count(sid), 1, "the settlement holds the entry")
	var rows := sk.entries_for(sid, "wood", Vector3i(0, 0, 0), 48.0, 6)
	tf.equal(rows.size(), 1, "settlement entries are queryable")
	tf.equal(rows[0].get("available"), true, "the shared entry is available")
	sk.mark_failure(sid, scell, 0.0)
	tf.equal(sk.entries_for(sid, "wood", Vector3i(0, 0, 0), 48.0, 6)[0].get("available"), true, "an individual navigation failure is not shared as unavailability")
	sk.mark_unavailable(sid, scell, 0.0)
	tf.equal(sk.entries_for(sid, "wood", Vector3i(0, 0, 0), 48.0, 6)[0].get("available"), false, "depletion updates communal availability")
	var foreign := SettlementKnowledge.new()
	tf.equal(foreign.entries_for(sid, "wood", Vector3i(0, 0, 0), 48.0, 6).size(), 0, "another knowledge owner cannot query the settlement")
	sk.remove(sid)
	tf.equal(sk.count(sid), 0, "removing a settlement erases its knowledge")
	tf.equal(sk.directory(sid, false), null, "the directory is gone after removal")

	var sk2 := SettlementKnowledge.new()
	sk2.record("s", Vector3i(3, 0, 3), "wood", Blocks.WOOD, Vector3i.ZERO, true, 1.0)
	var raw := sk2.save_data()
	tf.equal(raw is Dictionary, true, "settlement knowledge serializes to a dictionary")
	tf.equal(SettlementKnowledge.validate_saved(raw), "", "valid settlement knowledge passes validation")
	var sk3 := SettlementKnowledge.new()
	sk3.restore(raw)
	tf.equal(sk3.count("s"), 1, "restored settlement knowledge holds the entry")
	tf.equal(SettlementKnowledge.validate_saved(null), "", "null settlement knowledge is valid")
	tf.equal(SettlementKnowledge.validate_saved("nope") != "", true, "invalid settlement knowledge is rejected")

	# --- Persistence validation ---
	var rm := ResourceMemory.new()
	rm.record(cell, "wood", Blocks.WOOD, Vector3i.ZERO, true, 5.0)
	var rawmem := rm.save_data()
	tf.equal(rawmem is Array, true, "personal memory serializes to rows")
	tf.equal(ResourceMemory.validate_saved(rawmem), "", "valid memory rows pass validation")
	tf.equal(ResourceMemory.validate_saved(["bad"]), "Invalid resource memory entry.", "invalid memory rows are rejected")
	var rm2 := ResourceMemory.new()
	rm2.restore(["bad", {"cell": [1, 0, 1], "category": "wood", "block": Blocks.WOOD, "stand": [], "available": true, "provenance": "p", "seen": 1.0, "success": 0.0, "failures": 0}])
	tf.equal(rm2.count(), 1, "malformed rows are skipped")
	tf.equal(rm2.get_entry(Vector3i(1, 0, 1)).get("category"), "wood", "a valid row is restored")

	# --- Shared authoritative classification ---
	for block: int in [Blocks.BUSH, Blocks.BERRY_BUSH]:
		tf.equal(ResourceKinds.category_for_block(block), "berry", "wild berry blocks share one memory category")
	for block: int in [Blocks.WILD_CARROT, Blocks.WILD_POTATO, Blocks.WILD_TOMATO]:
		tf.check(ResourceKinds.category_for_block(block) != "", "wild crop %d is memory-classified" % block)
	tf.equal(ResourceKinds.observation_category(Blocks.BERRY_BUSH), "food", "modern berries are observable")
	tf.equal(ResourceKinds.observation_category(Blocks.WILD_CARROT), "wild_carrot", "wild carrots are observable")
	tf.equal(ResourceKinds.observation_category(Blocks.NATURAL_TRUNK), "wood", "natural trunks are observable as wood")
	tf.equal(ResourceKinds.observation_category(Blocks.COBBLESTONE), "cobblestone", "cobblestone is observable")
	for block: int in Items.HARVEST:
		var rule: Dictionary = Items.HARVEST[block]
		if String(rule.get("item", "")) != "":
			tf.check(ResourceKinds.category_for_block(block) != "", "item-yielding block %d has a memory category" % block)
			tf.check(ResourceKinds.observation_category(block) != "", "item-yielding block %d is observable" % block)
