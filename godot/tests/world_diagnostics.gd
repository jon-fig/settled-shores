extends SceneTree
## Read-only world diagnostics, safe to run headless:
##   godot --headless --path godot --script res://tests/world_diagnostics.gd
##   godot --headless --path godot --script res://tests/world_diagnostics.gd -- 1111 small 3
##
## With no arguments it compares representative seeds across every preset at
## the current generation version and prints one JSON object per world. It never
## writes world data or save files.

const Diagnostics = preload("res://scripts/world/world_diagnostics.gd")

const DEFAULT_CASES := [
	{"seed": 1111, "preset": "small"},
	{"seed": 7777, "preset": "small"},
	{"seed": 31337, "preset": "medium"},
	{"seed": 9001, "preset": "medium"},
	{"seed": 2026, "preset": "large"},
]

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var cases: Array = []
	if args.is_empty():
		cases = DEFAULT_CASES
	elif args.size() == 3 and args[0].is_valid_int() and args[1] in WorldConfig.PRESET_ORDER and args[2] in ["1", "2", "3"]:
		cases = [{"seed": args[0].to_int(), "preset": args[1], "version": args[2].to_int()}]
	else:
		printerr("Usage: world_diagnostics.gd [-- <seed> <small|medium|large> <1|2|3>]")
		quit(1)
		return

	for item: Dictionary in cases:
		var version := int(item.get("version", WorldGenerator.GENERATION_VERSION))
		var started := Time.get_ticks_usec()
		var stats: Dictionary = Diagnostics.analyze_seed(int(item["seed"]), String(item["preset"]), version)
		stats["analysis_ms"] = float(Time.get_ticks_usec() - started) / 1000.0
		print(JSON.stringify(stats))
	quit()
