extends RefCounted
var cells := {}
var simulation: WaterSimulation

func _inside(cell: Vector3i) -> bool:
	return cell.x >= 0 and cell.x < 32 and cell.z >= 0 and cell.z < 16 and cell.y >= 0 and cell.y < 8

func _read(cell: Vector3i) -> int:
	if cell.y == 0:
		return Blocks.STONE
	return cells.get(cell, Blocks.AIR)

func _write(edits: Array) -> void:
	for edit: Dictionary in edits:
		if edit.block == Blocks.AIR:
			cells.erase(edit.position)
		else:
			cells[edit.position] = edit.block
		simulation.changed(edit.position)

func settle() -> int:
	var ticks := 0
	while not simulation.pending.is_empty() and ticks < 2000:
		simulation.tick()
		ticks += 1
	return ticks

func run(tf: TestFramework) -> void:
	tf.begin_suite("Cellular water")
	simulation = WaterSimulation.new()
	simulation.configure(_read, _inside, _write)
	simulation.budget = 17
	var source := Vector3i(15, 3, 8)
	cells[source] = Blocks.SPRING
	simulation.changed(source)
	var count := simulation.pending.size()
	simulation.changed(source)
	tf.equal(simulation.pending.size(), count, "queue deduplicates edits")
	simulation.tick()
	tf.check(simulation.processed <= 17, "tick respects update budget")
	tf.check(settle() < 2000, "source flow converges")
	tf.equal(_read(source), Blocks.SPRING, "source remains stationary")
	tf.equal(Blocks.water_level(_read(Vector3i(15, 1, 8))), 8, "downward flow reaches floor")
	tf.equal(Blocks.water_level(_read(Vector3i(16, 1, 8))), 7, "flow crosses chunk boundary and loses level")
	tf.equal(_read(Vector3i(23, 1, 8)), Blocks.AIR, "horizontal reach is bounded")
	tf.equal(_read(Vector3i(15, 0, 8)), Blocks.STONE, "floor obstructs flow")
	cells.erase(source)
	simulation.changed(source)
	tf.check(settle() < 2000, "removed source converges")
	tf.equal(cells.size(), 0, "unsupported water fully recedes")
	var left := Vector3i(12, 1, 8)
	var right := Vector3i(18, 1, 8)
	cells[left] = Blocks.SPRING
	cells[right] = Blocks.SPRING
	simulation.changed(left)
	simulation.changed(right)
	settle()
	cells.erase(left)
	simulation.changed(left)
	settle()
	tf.check(Blocks.is_water(_read(Vector3i(15, 1, 8))), "second source sustains shared flow")
	cells.clear()
	simulation.clear()
	cells[left] = Blocks.SPRING
	cells[left + Vector3i.RIGHT] = Blocks.STONE
	simulation.changed(left)
	settle()
	tf.equal(_read(left + Vector3i.RIGHT), Blocks.STONE, "solid obstacle survives flow")
	cells.erase(left + Vector3i.RIGHT)
	simulation.changed(left + Vector3i.RIGHT)
	settle()
	tf.equal(Blocks.water_level(_read(left + Vector3i.RIGHT)), 7, "opening barrier activates flow")
	tf.check(not Blocks.is_solid(Blocks.SPRING), "source has no solid collision")
	tf.check(not Blocks.is_passable(Blocks.SPRING), "NPCs avoid water cells")
	var chunk := Chunk.new()
	chunk.set_block(Vector3i(2, 2, 2), Blocks.SPRING)
	var chunks := {Vector2i.ZERO: chunk}
	tf.equal(ChunkMesher.build_chunk_geometry(chunks, Vector2i.ZERO).faces.size(), 0, "water emits no terrain collision")
	tf.check(WaterMesh.build(chunks, Vector2i.ZERO) != null, "water emits separate surface")
	var world := VoxelWorld.new()
	world.chunks = chunks
	tf.check(world.contains_water(Vector3(2.5, 2.9, 2.5)), "point below source surface is submerged")
	tf.check(not world.contains_water(Vector3(2.5, 3.01, 2.5)), "point above source is dry")
	chunk.set_block(Vector3i(2, 2, 2), Blocks.flowing_water_id(2))
	tf.check(not world.contains_water(Vector3(2.5, 2.3, 2.5)), "shallow flow uses actual surface height")
	tf.check(world.contains_water(Vector3(2.5, 2.1, 2.5)), "point under shallow flow is wet")
	var payload := SaveManager.build_payload(4242, 4, 4, Vector3.ZERO, Vector3.ZERO, Vector2.ZERO, chunks)
	var decoded := SaveManager.decode_chunks(payload)
	tf.check(decoded.ok, "flowing IDs decode in saved chunk bytes")
	var bytes: PackedByteArray = decoded.chunks[Vector2i.ZERO]
	tf.equal(int(bytes[WorldConfig.chunk_index(Vector3i(2, 2, 2))]), Blocks.flowing_water_id(2), "saved water retains level")
	var with_drop := Vector3i(4, 2, 4)
	var with_bed := Vector3i(5, 2, 4)
	var open := Vector3i(6, 2, 4)
	world.drops[with_drop] = ["stone", 1]
	world.beds.footprint[with_bed] = true
	world._apply_water_edits([
		{"position": with_drop, "block": Blocks.flowing_water_id(7)},
		{"position": with_bed, "block": Blocks.flowing_water_id(7)},
		{"position": open, "block": Blocks.flowing_water_id(7)},
	])
	tf.equal(world.get_block(with_drop), Blocks.flowing_water_id(7), "flow fills a ground-item cell instead of leaving a dry pocket")
	tf.equal(world.get_block(with_bed), Blocks.AIR, "beds still keep their cells dry")
	tf.equal(world.get_block(open), Blocks.flowing_water_id(7), "one protected cell does not reject unrelated flow")
	tf.check(not world.set_block(with_drop, Blocks.STONE), "solid placement still refuses a ground-item cell")
	tf.equal(world.get_block(with_drop), Blocks.flowing_water_id(7), "the refused solid edit leaves the water in place")
	world.free()
