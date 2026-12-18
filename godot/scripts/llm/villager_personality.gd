class_name VillagerPersonality
extends RefCounted
## Short, separate identity prompts for the eight villager identities.
##
## The text is deliberately concise. It is kept out of the shared controller
## instructions, the action catalogue and the dynamic observation payload.

const IDENTITIES := {
	"vlg_1": {
		"name": "Ada", "role": "gatherer", "gender": "female",
		"personality": "determined and self-reliant",
	},
	"vlg_2": {
		"name": "Milo", "role": "forager", "gender": "male",
		"personality": "curious and talkative",
	},
	"vlg_3": {
		"name": "Tess", "role": "scout", "gender": "female",
		"personality": "cautious and methodical",
	},
	"vlg_4": {
		"name": "Juno", "role": "builder", "gender": "female",
		"personality": "practical and blunt",
	},
	"vlg_5": {
		"name": "Bram", "role": "woodcutter", "gender": "male",
		"personality": "steady and protective",
	},
	"vlg_6": {
		"name": "Ivy", "role": "herbalist", "gender": "female",
		"personality": "gentle and observant",
	},
	"vlg_7": {
		"name": "Sol", "role": "cook", "gender": "male",
		"personality": "cheerful and generous",
	},
	"vlg_8": {
		"name": "Leo", "role": "miner", "gender": "male",
		"personality": "bold and competitive",
	},
}

const FALLBACK := "calm and cooperative"

static func entry(actor_id: String) -> Dictionary:
	return (IDENTITIES.get(NpcDefinition.canonical_id(actor_id), {}) as Dictionary).duplicate(true)

static func identity(actor_id: String, display_name: String) -> String:
	var info := entry(actor_id)
	if info.is_empty():
		var safe_name := display_name.strip_edges()
		if safe_name == "":
			safe_name = "Villager"
		return "You are %s, a villager trying to survive. Personality: %s." % [safe_name, FALLBACK]
	return "You are %s, a %s %s villager trying to survive. Personality: %s." % [
		String(info.name), String(info.gender), String(info.role), String(info.personality),
	]

static func personality_text(actor_id: String) -> String:
	var info := entry(actor_id)
	return String(info.get("personality", FALLBACK))

static func role_text(actor_id: String) -> String:
	var info := entry(actor_id)
	return String(info.get("role", "villager"))
