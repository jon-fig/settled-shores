class_name TestFramework
extends RefCounted
## Minimal assertion helper used by the headless test scripts.

var checks := 0
var failures := 0
var _suite := ""

func begin_suite(name: String) -> void:
	_suite = name
	print("\n-- %s --" % name)

func check(condition: bool, message: String) -> void:
	checks += 1
	if condition:
		print("  ok   %s" % message)
	else:
		failures += 1
		printerr("  FAIL %s [%s]" % [message, _suite])

func equal(actual: Variant, expected: Variant, message: String) -> void:
	check(actual == expected, "%s (expected %s, got %s)" % [message, str(expected), str(actual)])

func not_equal(actual: Variant, expected: Variant, message: String) -> void:
	check(actual != expected, "%s (value should differ from %s)" % [message, str(expected)])

func summary() -> int:
	print("\n%d checks, %d failures" % [checks, failures])
	return failures
