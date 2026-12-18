class_name ConsoleCommandRegistry
extends RefCounted
## Registry for the developer console's explicitly registered commands.
##
## The registry only parses text, validates argument counts and calls a
## registered [Callable]. It never evaluates GDScript, shell commands or any
## user-provided code, and it knows nothing about the world simulation API.

## Commands receive a PackedStringArray of arguments and return a String.
const MAX_ARGUMENTS := 8

var _commands: Dictionary = {}

## Adds (or replaces) a command. [param handler] is called with the parsed
## argument array and must return the text to print.
func register(
	name: String,
	usage: String,
	description: String,
	min_args: int,
	max_args: int,
	handler: Callable
) -> void:
	_commands[name.to_lower()] = {
		"name": name.to_lower(),
		"usage": usage,
		"description": description,
		"min_args": min_args,
		"max_args": max_args,
		"handler": handler,
	}

func has_command(name: String) -> bool:
	return _commands.has(name.to_lower())

func command_names() -> Array[String]:
	var names: Array[String] = []
	for name: String in _commands.keys():
		names.append(name)
	names.sort()
	return names

## Parses a line into {ok, name, args, error}. Never runs anything.
func parse(input: String) -> Dictionary:
	var trimmed := input.strip_edges().trim_prefix("/")
	if trimmed.is_empty():
		return {"ok": false, "error": "type a command (try \"help\")"}

	var parts := trimmed.split(" ", false)
	if parts.is_empty():
		return {"ok": false, "error": "type a command (try \"help\")"}
	if parts.size() > MAX_ARGUMENTS + 1:
		return {"ok": false, "error": "too many arguments (maximum %d)" % MAX_ARGUMENTS}

	var name := String(parts[0]).to_lower()
	if not _commands.has(name):
		return {"ok": false, "error": "unknown command \"%s\" (try \"help\")" % name}

	var command: Dictionary = _commands[name]
	var args := parts.slice(1)
	if args.size() < int(command["min_args"]) or args.size() > int(command["max_args"]):
		return {"ok": false, "error": "usage: %s. %s" % [command.usage, command.description]}

	return {"ok": true, "name": name, "args": args, "error": ""}

## Parses and runs one console line. Returns the output text ("" for silence),
## with errors prefixed by "Error: ".
func execute(input: String) -> String:
	var parsed := parse(input)
	if not parsed["ok"]:
		return "Error: " + String(parsed["error"])

	var command: Dictionary = _commands[String(parsed["name"])]
	var result: Variant = command["handler"].call(parsed["args"])
	if result == null:
		return ""
	return String(result)

func help_text(topic := "") -> String:
	if topic != "":
		var key := topic.to_lower().trim_prefix("/")
		if not _commands.has(key):
			return "Error: unknown command '%s'." % topic
		return "%s\nUsage: %s" % [_commands[key].description, _commands[key].usage]
	var lines: Array[String] = ["Commands:"]
	for name: String in command_names():
		var command: Dictionary = _commands[name]
		var usage := String(command["usage"])
		var padding := maxi(1, 26 - usage.length())
		lines.append("  " + usage + " ".repeat(padding) + String(command["description"]))
	return "\n".join(lines)

## Parses a numeric argument, rejecting non-numbers and non-finite values
## ("inf", "nan", overflowing exponents).
static func parse_number(text: String) -> Dictionary:
	var stripped := text.strip_edges()
	if stripped.is_empty() or not stripped.is_valid_float():
		return {"ok": false, "error": "\"%s\" is not a number" % text}
	var value := stripped.to_float()
	if not is_finite(value):
		return {"ok": false, "error": "\"%s\" is not a finite number" % text}
	return {"ok": true, "value": value}
